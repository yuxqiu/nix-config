{
  flake.modules.nixos.bt-proximity-lock =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # BlueZ clears a device's RSSI only when discovery ends: when its last
      # discovery client stops, or the adapter stops (src/adapter.c,
      # discovery_cleanup). While discovery runs, a device that stopped
      # advertising keeps its last reading, so a stale reading looks
      # identical to a live one. The signal's value is the only real
      # freshness signal: react to it weakening, not just to it existing.
      #
      # The threshold, the confirmation poll interval and the number of weak
      # polls that confirm a departure are the owner's chosen values, not
      # measured. A measurement would be the device's RSSI on cedrus's
      # adapter at the desk and after walking away.
      rssiThresholdDbm = -80;
      confirmPollIntervalSeconds = 10;
      confirmPollsRequired = 3;
      # bt-proximity-lock <mac-file>: locks every session (loginctl lock-sessions)
      # when the paired Bluetooth device whose MAC address is in <mac-file> goes out
      # of range, judged by its RSSI as BlueZ reports it over D-Bus.
      #
      # Exits non-zero on any error it does not expect (the service restarts it);
      # the expected ones are named where they are caught.
      bt-proximity-lock =
        pkgs.writers.writePython3Bin "bt-proximity-lock"
          {
            libraries = [ pkgs.python3Packages.dbus-next ];
            flakeIgnore = [
              "E501" # long lines
            ];
          }
          ''
            import asyncio
            import subprocess
            import sys

            from dbus_next.aio import MessageBus
            from dbus_next.constants import BusType
            from dbus_next.errors import DBusError

            RSSI_THRESHOLD_DBM = ${toString rssiThresholdDbm}
            CONFIRM_POLL_INTERVAL_SECONDS = ${toString confirmPollIntervalSeconds}
            CONFIRM_POLLS_REQUIRED = ${toString confirmPollsRequired}
            LOGINCTL = "${pkgs.systemd}/bin/loginctl"


            def log(message):
                print(message, file=sys.stderr, flush=True)


            def read_mac(mac_file):
                with open(mac_file) as f:
                    return f.read().strip()


            def mac_to_device_path(adapter_path, mac):
                return f"{adapter_path}/dev_{mac.replace(':', '_')}"


            async def find_adapter_path(bus):
                introspection = await bus.introspect("org.bluez", "/")
                root = bus.get_proxy_object("org.bluez", "/", introspection)
                manager = root.get_interface("org.freedesktop.DBus.ObjectManager")
                objects = await manager.call_get_managed_objects()
                for path, ifaces in objects.items():
                    if "org.bluez.Adapter1" in ifaces:
                        return path
                raise RuntimeError("no Bluetooth adapter found")


            def is_present(rssi):
                return rssi is not None and rssi.value >= RSSI_THRESHOLD_DBM


            async def main(mac_file):
                mac = read_mac(mac_file)
                bus = await MessageBus(bus_type=BusType.SYSTEM).connect()
                adapter_path = await find_adapter_path(bus)
                device_path = mac_to_device_path(adapter_path, mac)

                adapter_introspection = await bus.introspect("org.bluez", adapter_path)
                adapter_obj = bus.get_proxy_object("org.bluez", adapter_path, adapter_introspection)
                adapter = adapter_obj.get_interface("org.bluez.Adapter1")
                adapter_props = adapter_obj.get_interface("org.freedesktop.DBus.Properties")

                device_introspection = await bus.introspect("org.bluez", device_path)
                device_obj = bus.get_proxy_object("org.bluez", device_path, device_introspection)
                device_props = device_obj.get_interface("org.freedesktop.DBus.Properties")

                # A task started from a signal handler fails on its own, unseen by
                # anyone awaiting it; its exception ends main instead.
                failure = asyncio.get_running_loop().create_future()

                def on_task_done(task):
                    if not task.cancelled() and task.exception() is not None and not failure.done():
                        failure.set_exception(task.exception())

                def spawn(coroutine):
                    asyncio.create_task(coroutine).add_done_callback(on_task_done)

                # Presence is tri-state, not a bool: only a present ->
                # absent transition ever locks, and only once - a fresh
                # start ("unknown") can't lock off a stale reading, and
                # staying absent can't repeat-lock. A single weak RSSI
                # reading only starts a short burst of active confirmation
                # reads rather than locking immediately (one weak sample is
                # often just multipath fading, not a real departure) or
                # waiting for a second natural signal (gaps of up to ~90s
                # between readings are normal for a stationary device). A
                # device that goes silent without ever reporting one weak
                # reading at all (e.g. Bluetooth switched off outright)
                # isn't detected - there's no fallback timeout for that.
                state = {"presence": "unknown", "confirming": False}

                # Started by on_device_props_changed, which sets "confirming"
                # before the task first runs, so a second weak reading cannot
                # start another burst.
                async def confirm_departure():
                    try:
                        weak_count = 0
                        while True:
                            await asyncio.sleep(CONFIRM_POLL_INTERVAL_SECONDS)
                            # A device BlueZ can no longer read (removed, or its
                            # object gone) gives no reading, which counts as weak:
                            # it cannot confirm it is still here.
                            try:
                                rssi = (
                                    await device_props.call_get_all("org.bluez.Device1")
                                ).get("RSSI")
                            except DBusError as e:
                                log(f"no reading of the device: {e.type}: {e.text}")
                                rssi = None
                            if is_present(rssi):
                                state["presence"] = "present"
                                return
                            weak_count += 1
                            if weak_count >= CONFIRM_POLLS_REQUIRED:
                                log(
                                    f"locking: RSSI={rssi.value if rssi else None} "
                                    f"confirmed weak over {weak_count} active reads"
                                )
                                subprocess.run([LOGINCTL, "lock-sessions"], check=True)
                                state["presence"] = "absent"
                                return
                    finally:
                        state["confirming"] = False

                def on_device_props_changed(interface, changed, invalidated):
                    if interface != "org.bluez.Device1":
                        return
                    if "RSSI" not in changed:
                        return
                    if is_present(changed["RSSI"]):
                        state["presence"] = "present"
                    elif state["presence"] == "present" and not state["confirming"]:
                        state["confirming"] = True
                        spawn(confirm_departure())

                device_props.on_properties_changed(on_device_props_changed)

                # BlueZ ties a discovery session to the client that
                # requested it and keeps discovering while any client holds
                # one, so keeping this process's connection open is what
                # keeps RSSI updates flowing. Requested even when the adapter
                # is already discovering for another client, whose session
                # can end at any time. Re-issued when the adapter is
                # (re-)powered on, since that drops any existing session
                # along with the radio itself.
                async def ensure_discovery():
                    # BlueZ's StartDiscovery (src/adapter.c) answers NotReady when
                    # the adapter was powered off again meanwhile (the next
                    # power-on retries) and InProgress when this client already
                    # has a session.
                    try:
                        await adapter.call_start_discovery()
                    except DBusError as e:
                        if e.type not in ("org.bluez.Error.NotReady", "org.bluez.Error.InProgress"):
                            raise
                        log(f"discovery not started: {e.type}: {e.text}")

                def on_adapter_props_changed(interface, changed, invalidated):
                    if interface != "org.bluez.Adapter1":
                        return
                    powered = changed.get("Powered")
                    if powered is not None and powered.value:
                        spawn(ensure_discovery())

                adapter_props.on_properties_changed(on_adapter_props_changed)

                # Seed from whatever BlueZ already knows, in case the
                # device was already visible before this started.
                current = await device_props.call_get_all("org.bluez.Device1")
                if is_present(current.get("RSSI")):
                    state["presence"] = "present"

                if (await adapter_props.call_get("org.bluez.Adapter1", "Powered")).value:
                    await ensure_discovery()

                # Everything from here is driven by the signal handlers
                # above, until a task they started fails.
                await failure


            if len(sys.argv) != 2:
                sys.exit("usage: bt-proximity-lock <mac-file>")
            asyncio.run(main(sys.argv[1]))
          '';
    in
    {
      # Runs as its own unprivileged system account rather than the
      # interactive user, so anything running as that user can't read the
      # device secret just by sharing its UID.
      users.users.bt-proximity-lock = {
        isSystemUser = true;
        group = "bt-proximity-lock";
      };
      users.groups.bt-proximity-lock = { };

      # The tracked device's MAC, under a deliberately generic key: it is a
      # stable identifier for a specific device, so its key name shouldn't
      # advertise what it's for in the (public, plaintext-keyed) sops file.
      sops.secrets."aux_token" = {
        owner = "bt-proximity-lock";
        mode = "0400";
      };

      # loginctl lock-sessions requires auth_admin by default; grant it to
      # this one service account instead of running the daemon as root.
      security.polkit.extraConfig = ''
        polkit.addRule(function (action, subject) {
          if (
            action.id == "org.freedesktop.login1.lock-sessions" &&
            subject.user == "bt-proximity-lock"
          ) {
            return polkit.Result.YES;
          }
        });
      '';

      systemd.services.bt-proximity-lock = {
        description = "Lock the session when a paired Bluetooth device goes out of range";
        after = [ "bluetooth.target" ];
        wants = [ "bluetooth.target" ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          User = "bt-proximity-lock";
          Group = "bt-proximity-lock";
          ExecStart = "${lib.getExe bt-proximity-lock} ${config.sops.secrets."aux_token".path}";
          Restart = "on-failure";
          # 5 restarts 5 s apart take 25 s, past systemd's default start
          # limit (5 starts in 10 s, DefaultStartLimitBurst and
          # DefaultStartLimitIntervalSec), so repeated crashes are retried
          # rather than leaving the service stopped.
          RestartSec = 5;

          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
        };
      };
    };
}
