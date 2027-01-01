# VM test: pass-ssh (modules/cli/pass-ssh.nix) and the pass-fetch it logs in
# with (packages/pass-fetch.nix), with a fake Proton Pass, and
# dracaena's agent (modules/cli/ssh/openssh-agent.nix). The login is attacked by
# another process of the agent's owner; the same attack on a pass-fetch whose
# unit runs as that owner succeeds.
{
  pkgs,
  homeManagerOpensshAgent,
  genericBase,
  home-manager,
  sshure,
}:
let
  # Proton Pass with the items in /etc/vault.json: the interface of pass-cli
  # 2.8.2 that pass-fetch uses. It keeps a login in the session directory, as
  # .session/login.key, and Proton's side of it as /var/fake/server-session.
  # `login` waits while /var/fake/hold-login exists, `item view` while
  # /var/fake/hold does.
  fakePassCli = pkgs.writeShellApplication {
    name = "pass-cli";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      echo "$*" >> /var/fake/log
      session="$PROTON_PASS_SESSION_DIR/.session"
      [ "$PROTON_PASS_KEY_PROVIDER" = fs ]
      logged_in() { [ -e "$session/login.key" ] || { echo "This operation requires an authenticated client" >&2; exit 1; }; }
      hold() { while [ -e "$1" ]; do sleep 0.1; done; }
      case "$*" in
        login)
          [ ! -e "$session" ] || { echo "Already authenticated" >&2; exit 1; }
          echo "https://account.proton.me/desktop/login?app=pass#payload=fake"
          hold /var/fake/hold-login
          (umask 077; mkdir "$session"; echo "login=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d " \n")" > "$session/login.key")
          touch /var/fake/server-session
          ;;
        "item list --vault-name ssh --filter-state active --output json")
          logged_in
          jq '{items: [.items[] | {id, title}]}' /etc/vault.json
          ;;
        "item view --vault-name ssh --item-id="*" --field private_key")
          logged_in
          id="''${5#--item-id=}"
          hold /var/fake/hold
          file="$(jq -r --arg id "$id" '.items[] | select(.id == $id) | .file' /etc/vault.json)"
          cat "$file"
          ;;
        logout)
          if [ ! -e "$session/login.key" ]; then
            echo "There was not an active session, you are already logged out" >&2
            exit 0
          fi
          [ ! -e /var/fake/fail-logout ] || { echo "Error logging out" >&2; exit 1; }
          rm /var/fake/server-session
          rm -r "$session"
          ;;
        *) echo "fake pass-cli: unexpected: $*" >&2; exit 2 ;;
      esac
    '';
  };

  # Two keys, and one title used twice. Made at build time, so the private
  # keys are in the store; the test looks for them everywhere else.
  testKeys = pkgs.runCommand "pass-ssh-test-keys" { nativeBuildInputs = [ pkgs.openssh ]; } ''
    mkdir $out
    for name in deploy other; do
      ssh-keygen -q -t ed25519 -N "" -C "$name@test" -f $out/$name
    done
    chmod 644 $out/*
  '';
  item = id: title: file: {
    inherit id title;
    file = "${testKeys}/${file}";
  };

  passFetch = pkgs.callPackage ../packages/pass-fetch.nix { proton-pass-cli = fakePassCli; };
  # Imported as a file, to give it this pass-fetch.
  nixosPassSsh =
    (import ../modules/cli/pass-ssh.nix {
      inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pass-fetch = passFetch;
    }).flake.modules.nixos.pass-ssh;

  # Prints what the caller can read of the login: every process's environment
  # and open files, and the session files, also through each process's view of
  # the file system. A login is random, so this script's own text is not a match.
  attack = pkgs.writeShellScriptBin "attack" ''
    for process in /proc/[0-9]*; do
      tr '\0' '\n' < "$process/environ"
      for root in "" "$process/root"; do
        for file in "$process"/fd/* "$root"/run/{,private/}pass-fetch-*/.session/*; do
          [ -f "$file" ] && cat "$file"
        done
      done
    done 2>/dev/null | grep -a -E -o "login=[0-9a-f]{32}" | sort -u
  '';
in
pkgs.testers.runNixOSTest {
  name = "pass-ssh";
  # Measured 245 to 404 s under TCG (no KVM) on a busy machine; over four times
  # that.
  globalTimeout = 1800;

  nodes.machine =
    { config, lib, ... }:
    {
      imports = [
        genericBase
        nixosPassSsh
        home-manager
      ];
      # As modules/security/hardening.nix sets it.
      boot.kernel.sysctl."kernel.yama.ptrace_scope" = 1;

      environment.etc."vault.json".text = builtins.toJSON {
        items = [
          (item "-id1" "deploy" "deploy")
          (item "id2" "other" "other")
          (item "id3" "twice" "deploy")
          (item "id4" "twice" "other")
        ];
      };
      # The fake's files, writable from pass-fetch's units (pass-fetch-<pid>),
      # which see the rest of the system read-only.
      systemd.tmpfiles.rules = [ "d /var/fake 0777 root root" ];
      systemd.packages = [
        (pkgs.writeTextDir "lib/systemd/system/pass-fetch-.service.d/fake.conf" ''
          [Service]
          ReadWritePaths=/var/fake
        '')
      ];

      users.users.alice = {
        isNormalUser = true;
        uid = 1000;
        linger = true;
        shell = pkgs.zsh;
        openssh.authorizedKeys.keyFiles = [ "${testKeys}/other.pub" ];
      };
      programs.zsh.enable = true;
      services.openssh.enable = true;
      # sops-tools runs pass-fetch as the user.
      security.sudo.extraRules = [
        {
          users = [ "alice" ];
          commands = [
            {
              command = "ALL";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
      programs.pass-ssh = {
        user = "alice";
        agentSocket = "ssh-agent";
      };
      # dracaena's agent.
      home-manager.users.alice = {
        imports = [ homeManagerOpensshAgent ];
        programs.zsh.enable = true;
        home.stateVersion = lib.trivial.release;
      };

      # cedrus's agent, which refuses root.
      systemd.user.services.sshure = {
        wantedBy = [ "default.target" ];
        serviceConfig.ExecStart = "${sshure}/bin/sshure agent --backend ${pkgs.openssh}/bin/ssh-agent";
      };
      specialisation.sshure.configuration = {
        programs.pass-ssh.agentSocket = lib.mkForce "sshure/agent.sock";
      };

      environment.systemPackages = [
        pkgs.openssh
        attack
        # The same with the unit running as alice.
        (pkgs.runCommand "pass-ssh-unconfined" { } ''
          mkdir -p $out/bin
          sed 's/DynamicUser=yes/User=alice/' ${lib.getExe passFetch} > $out/bin/pass-fetch
          grep -q User=alice $out/bin/pass-fetch
          sed "s|${passFetch}/bin|$out/bin|" \
            ${
              lib.getExe (lib.findFirst (p: lib.getName p == "pass-ssh") null config.environment.systemPackages)
            } \
            > $out/bin/pass-ssh-unconfined
          grep -q "$out/bin" $out/bin/pass-ssh-unconfined
          chmod +x $out/bin/*
        '')
      ];
    };

  testScript = ''
    import json

    SSHURE = "/run/current-system/specialisation/sshure/sw/bin/pass-ssh"
    # Where a login's files are while it exists.
    SESSIONS = "/run/pass-fetch-* /run/private/pass-fetch-*"


    def as_alice(command, socket="ssh-agent"):
        return f"SSH_AUTH_SOCK=/run/user/1000/{socket} runuser -u alice -- {command}"


    def loaded(socket="ssh-agent"):
        _, out = machine.execute(as_alice("ssh-add -L", socket))
        return sorted(line.split()[2] for line in out.splitlines() if line.startswith("ssh-"))


    def reset():
        """Nothing loaded, nothing held, an empty log of the fake's calls."""
        machine.succeed("rm -f /var/fake/*; touch /var/fake/log; chmod 666 /var/fake/log")
        machine.execute(as_alice("ssh-add -D"))


    def start(command):
        """Runs `command` in the background: its pid goes to /tmp/pid, its exit status to /tmp/status."""
        machine.succeed(
            "rm -f /tmp/status; "
            # A background job ignores SIGINT; a command in a terminal does not.
            f"(setsid bash -c 'echo $$ > /tmp/pid; exec env --default-signal=INT {command}' && echo 0 > /tmp/status || echo $? > /tmp/status)"
            " > /tmp/out 2>&1 < /dev/null &"
        )


    def finished():
        machine.wait_until_succeeds("test -s /tmp/status")
        return int(machine.succeed("cat /tmp/status"))


    def wait_for_call(call):
        machine.wait_until_succeeds(f"grep -q '^{call}' /var/fake/log")


    def logged_out():
        machine.fail(f"ls -d {SESSIONS}")
        machine.fail("test -e /var/fake/server-session")
        units = machine.succeed("systemctl list-units --all --plain --no-legend 'pass-fetch-*'")
        assert units == "", units


    machine.wait_for_unit("multi-user.target")
    machine.wait_for_file("/run/user/1000/ssh-agent")
    machine.wait_for_file("/run/user/1000/sshure/agent.sock")
    machine.wait_for_unit("sshd.service")
    reset()

    with subtest("without a key: usage, no login"):
        status, out = machine.execute("pass-ssh 2>&1")
        assert status == 2 and "Usage: pass-ssh KEY" in out, out
        machine.fail("test -s /var/fake/log")

    with subtest("completion names the flake's keys, no login"):
        out = machine.succeed(as_alice("pass-ssh __complete x"))
        assert "general-ssh\tSSH key" in out, out
        machine.fail("test -s /var/fake/log")

    with subtest("only the named key is loaded; the login link is shown, the key is not"):
        out = machine.succeed("pass-ssh deploy 2>&1")
        assert loaded() == ["deploy@test"], loaded()
        assert "https://account.proton.me/desktop/login" in out, out
        assert "PRIVATE KEY" not in out, out
        logged_out()

    with subtest("the agent runs with nobody logged in, and an ssh login finds it"):
        login = "ssh -o StrictHostKeyChecking=no -i /root/other alice@localhost"
        machine.succeed("install -m 600 ${testKeys}/other /root/other")
        for command in ["ssh-add -L", "zsh -lc 'ssh-add -L'", "zsh -ic 'ssh-add -L'"]:
            out = machine.succeed(f"{login} {json.dumps(command)}")
            assert "deploy@test" in out, out

    with subtest("several keys"):
        reset()
        machine.succeed("pass-ssh other deploy")
        assert loaded() == ["deploy@test", "other@test"], loaded()
        logged_out()

    with subtest("an unknown or ambiguous name adds nothing"):
        for name, message in [("nope", "no item named 'nope'"), ("twice", "2 items are named 'twice'")]:
            reset()
            status, out = machine.execute(f"pass-ssh deploy {name} 2>&1")
            assert status == 1 and message in out, out
            assert "item view" not in machine.succeed("cat /var/fake/log")
            assert loaded() == [], loaded()
            logged_out()

    with subtest("no agent: fails before the login"):
        reset()
        machine.succeed("systemctl --user -M alice@ stop ssh-agent")
        machine.fail("pass-ssh deploy")
        machine.fail("test -s /var/fake/log")
        machine.succeed("systemctl --user -M alice@ start ssh-agent")
        machine.wait_until_succeeds(as_alice("ssh-add -l") + " || test $? -eq 1")

    with subtest("sshure, which refuses root, takes the key"):
        reset()
        machine.succeed(f"{SSHURE} deploy")
        assert loaded("sshure/agent.sock") == ["deploy@test"], loaded("sshure/agent.sock")
        assert loaded() == [], loaded()
        logged_out()

    with subtest("signals log out and add nothing, at the login link and while logged in"):
        for hold, call in [("hold-login", "login"), ("hold", "item view")]:
            for signal, status in [("INT", 130), ("TERM", 143), ("HUP", 129)]:
                reset()
                machine.succeed(f"touch /var/fake/{hold}")
                start("pass-ssh deploy")
                wait_for_call(call)
                # To the whole process group, as a terminal sends them.
                machine.succeed(f"kill -{signal} -- -$(cat /tmp/pid)")
                got = finished()
                assert got == status, (hold, signal, got)
                assert "logout" in machine.succeed("cat /var/fake/log")
                logged_out()
                assert loaded() == [], loaded()

    with subtest("pass-ssh itself killed: stopping the unit, as RuntimeMaxSec will, logs out"):
        reset()
        machine.succeed("touch /var/fake/hold")
        start("pass-ssh deploy")
        wait_for_call("item view")
        out = machine.succeed("systemctl show -p RuntimeMaxUSec 'pass-fetch-*'")
        assert out.strip() == "RuntimeMaxUSec=15min", out
        machine.succeed("kill -KILL $(cat /tmp/pid)")
        machine.succeed("systemctl stop 'pass-fetch-*'")
        logged_out()
        assert loaded() == [], loaded()

    with subtest("pass-fetch as a user, through sudo, and as root: prints the item, and Ctrl-C logs out"):
        reset()
        fetch = "${pkgs.lib.getExe passFetch} ssh private_key deploy"
        out = machine.succeed(as_alice(f"{fetch} 2>/dev/null") + " | tr -d '\\0' | cmp - ${testKeys}/deploy && echo same")
        assert out.strip() == "same", out
        logged_out()
        # A background job of the test's shell ignores SIGINT; a terminal's does not.
        terminal = "env --default-signal=INT script -qec 'bash /tmp/caller' /dev/null"
        for run, hold, call in [
            (as_alice(terminal), "hold-login", "login"),
            (as_alice(terminal), "hold", "item view"),
            (terminal, "hold-login", "login"),
        ]:
            reset()
            machine.succeed(f"touch /var/fake/{hold}; rm -f /tmp/keys /tmp/done; mkfifo -m 666 /tmp/keys")
            # As sops-tools calls it, in a terminal that the test types into.
            caller = f"IFS= read -r -d x key < <(exec {fetch}) && wait $!"
            machine.succeed(f"cat > /tmp/caller <<'END'\n{caller}\nEND")
            machine.succeed(
                "(sleep infinity > /tmp/keys & echo $! > /tmp/keeper; "
                + run
                + " < /tmp/keys > /tmp/out 2>&1 || true; touch /tmp/done) > /dev/null 2>&1 &"
            )
            wait_for_call(call)
            machine.succeed("printf '\\003' > /tmp/keys")
            machine.wait_for_file("/tmp/done", timeout=60)
            machine.wait_until_succeeds("grep -q '^logout' /var/fake/log", timeout=30)
            machine.wait_until_fails(f"ls -d {SESSIONS}", timeout=30)
            machine.fail("test -e /var/fake/server-session")
            machine.execute("kill $(cat /tmp/keeper)")

    with subtest("a failed logout is loud and adds nothing"):
        reset()
        machine.succeed("touch /var/fake/fail-logout")
        status, out = machine.execute("pass-ssh deploy 2>&1")
        assert status == 1 and "LOGOUT FAILED" in out, out
        assert loaded() == [], loaded()
        machine.fail(f"ls -d {SESSIONS}")

    # The login is held open at `item view` while alice attacks it.
    for command, readable in [("pass-ssh", False), ("pass-ssh-unconfined", True)]:
        with subtest(f"{command}: alice's other processes {'can' if readable else 'cannot'} read the login"):
            reset()
            machine.succeed("touch /var/fake/hold")
            start(f"{command} deploy")
            wait_for_call("item view")
            # Root finds it, so the attack looks in the right places.
            login = machine.succeed("cat /run/pass-fetch-*/.session/login.key").strip()
            assert login in machine.execute("attack")[1]
            stolen = machine.execute(as_alice("attack"))[1]
            assert (login in stolen) == readable, (login, stolen)
            machine.succeed("rm /var/fake/hold")
            assert finished() == 0, machine.succeed("cat /tmp/out")
            assert loaded() == ["deploy@test"], loaded()
            logged_out()

    with subtest("the private key is in no file, argument list, environment or log"):
        reset()
        # A line of the private part, read from a file so that no command
        # searching for it has it as an argument.
        machine.succeed("sed -n 4p ${testKeys}/deploy > /root/needle; test $(wc -c < /root/needle) -gt 20")
        search = "grep -a -F -f /root/needle"
        machine.succeed(f"{search} -q ${testKeys}/deploy")
        # A stopped agent keeps ssh-add waiting with the key.
        machine.succeed("touch /var/fake/hold")
        start("pass-ssh deploy")
        wait_for_call("item view")
        machine.succeed("systemctl --user -M alice@ kill -s STOP ssh-agent; rm /var/fake/hold")
        machine.wait_until_succeeds("pgrep -x ssh-add")
        pid = machine.succeed("pgrep -x ssh-add").strip()
        machine.fail(f"cat /proc/[0-9]*/cmdline /proc/[0-9]*/environ 2>/dev/null | {search}")
        machine.fail(f"{search} -r -l -D skip /tmp /var /run /home /dev/shm /etc")
        machine.fail(f"journalctl --no-pager --all | {search}")
        # ssh-add acts as alice, and still her processes cannot look into it.
        machine.fail(as_alice(f"cat /proc/{pid}/environ"))
        machine.fail(as_alice(f"ls -l /proc/{pid}/fd/0"))
        # They can with an ordinary ssh-add of hers.
        machine.succeed(f"({as_alice('ssh-add -l')} > /dev/null 2>&1 &)")
        machine.wait_until_succeeds(f"test -n \"$(pgrep -x ssh-add | grep -vx {pid})\"")
        plain = machine.succeed(f"pgrep -x ssh-add | grep -vx {pid}").strip()
        machine.succeed(as_alice(f"ls -l /proc/{plain}/fd/0"))

        machine.succeed("systemctl --user -M alice@ kill -s CONT ssh-agent")
        assert finished() == 0, machine.succeed("cat /tmp/out")
        assert loaded() == ["deploy@test"], loaded()
  '';
}
