{
  flake.modules.homeManager.handy =
    { pkgs, ... }:
    let
      # Handy downloads models with hf-hub, which reads HF_HOME (default
      # ~/.cache/huggingface; Handy's own portable mode does the same). Point it
      # into Handy's data directory so the model is kept with its settings.
      handy = pkgs.symlinkJoin {
        name = "handy";
        paths = [ pkgs.handy ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/handy \
            --run 'export HF_HOME="''${HF_HOME:-$HOME/.local/share/com.pais.handy/huggingface}"'
        '';
        meta.mainProgram = "handy";
      };

      # In $XDG_RUNTIME_DIR. Present while a transcription runs; holds the
      # microphone (the default source at start) and its mute state from before
      # it started, one per line.
      micStateFileName = "handy-stt-mic-state";

      # Toggles Handy's transcription with the default microphone unmuted for its
      # duration: unmutes it on start and, on stop or when Handy fails, restores
      # that same microphone's mute state from before the start.
      handy-stt = pkgs.writeShellApplication {
        name = "handy-stt";
        runtimeInputs = [
          handy
          pkgs.pulseaudio
        ];
        text = ''
          readonly MIC_STATE_FILE="''${XDG_RUNTIME_DIR:?}/${micStateFileName}"

          save_and_unmute_default_mic() {
            local mic muted=no
            mic=$(pactl get-default-source)
            if [[ $(pactl get-source-mute "$mic") == "Mute: yes" ]]; then
              muted=yes
            fi
            printf '%s\n%s\n' "$mic" "$muted" > "$MIC_STATE_FILE"
            pactl set-source-mute "$mic" 0
          }
          restore_mic() {
            local mic was_muted
            { read -r mic; read -r was_muted; } < "$MIC_STATE_FILE"
            rm "$MIC_STATE_FILE"
            if [[ "$was_muted" == yes ]]; then
              pactl set-source-mute "$mic" 1
            fi
          }

          if [[ -f "$MIC_STATE_FILE" ]]; then
            stopping=true
          else
            stopping=false
            save_and_unmute_default_mic
          fi
          handy --toggle-transcription || {
            restore_mic
            exit 1
          }
          if $stopping; then
            restore_mic
          fi
        '';
      };
    in
    {
      # Settings (incl. onboarding and the chosen model), history, recordings
      # and, through the wrapper's HF_HOME, the downloaded model.
      persistence.directories = [ ".local/share/com.pais.handy" ];
      home.packages = [ handy ];

      # Keep Handy's in-app "Launch at startup" off: it pins the store path in
      # ~/.config/autostart/Handy.desktop, so it never follows updates.
      systemd.user.services.handy = {
        Unit = {
          Description = "Handy speech-to-text";
          PartOf = [ "graphical-session.target" ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          # handy-stt takes its state file's presence to mean a transcription
          # is running; one left by a Handy that died mid-transcription would
          # make the next press start one with the microphone re-muted.
          ExecStartPre = "${pkgs.coreutils}/bin/rm -f %t/${micStateFileName}";
          ExecStart = "${handy}/bin/handy";
          Restart = "on-failure";
          # 5 restarts 5 s apart take 25 s, past systemd's default start
          # limit (5 starts in 10 s, DefaultStartLimitBurst and
          # DefaultStartLimitIntervalSec), so repeated crashes are retried
          # rather than leaving the service stopped.
          RestartSec = 5;
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };

      wayland.windowManager.niri.settings.binds."Mod+D" = {
        spawn-sh = "${handy-stt}/bin/handy-stt";
      };
    };
}
