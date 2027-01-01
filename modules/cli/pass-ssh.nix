# pass-ssh KEY...: loads the named SSH keys from the Proton Pass vault `ssh`
# into the ssh-agent of `programs.pass-ssh.user`. pass-fetch logs in to Proton
# Pass and out again, apart from the user's own processes; the keys come from it
# through a pipe and are added once the login is gone.
#
# It needs root, for pass-fetch and to keep the keys from the user's other
# processes while it adds them.
{ inputs, ... }:
{
  flake.modules.nixos.pass-ssh =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.programs.pass-ssh;

      pass-ssh = pkgs.callPackage ../../lib/completion { } (
        pkgs.writeShellApplication {
          name = "pass-ssh";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.openssh
            pkgs.util-linux
            inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pass-fetch
          ];
          text = ''
            # `pass-ssh __complete WORD...` (lib/completion/completion.zsh): the
            # owner's keys this flake knows by name. Asking Proton Pass for its
            # names would need a login.
            if [ "''${1-}" = __complete ]; then
              printf '%s\tSSH key\n' ${lib.escapeShellArgs (lib.attrNames config.identity.keys)}
              exit 0
            fi

            if [ $# -eq 0 ]; then
              echo "Usage: pass-ssh KEY..." >&2
              echo "  KEY: title of an SSH key in the Proton Pass vault ssh" >&2
              exit 2
            fi
            if [ "$EUID" -ne 0 ]; then
              exec sudo "$0" "$@"
            fi

            uid="$(id -u ${lib.escapeShellArg cfg.user})"
            # ssh-add as the agent's owner, whom sshure requires even of root.
            # The real user id stays another one (nobody), which makes the
            # kernel hide the process, and the key in its pipe, from the
            # owner's other processes (ptrace(2), "Ptrace access mode checking").
            agent_ssh_add() {
              SSH_AUTH_SOCK="/run/user/$uid/"${lib.escapeShellArg cfg.agentSocket} \
                setpriv --ruid nobody --euid "$uid" --regid nogroup --clear-groups \
                --inh-caps=-all --bounding-set=-all --no-new-privs ssh-add "$@"
            }
            # Before the login: an agent that is not there fails here. Exit
            # status 1 means it has no keys yet.
            agent_ssh_add -l >/dev/null || [ $? -eq 1 ] || exit 1

            # pass-fetch logs out before it ends, so wait for it.
            stop_fetch() {
              trap "" INT TERM HUP
              kill "$fetcher" 2>/dev/null || true
              wait "$fetcher" 2>/dev/null || true
            }
            trap 'exit 129' HUP
            trap 'exit 130' INT
            trap 'exit 143' TERM

            exec {fetched}< <(exec pass-fetch ssh private_key "$@")
            fetcher=$!
            trap stop_fetch EXIT
            mapfile -d "" -u "$fetched" keys
            if ! wait "$fetcher"; then
              echo "pass-ssh: failed; no key was added" >&2
              exit 1
            fi
            for key in "''${keys[@]}"; do
              printf '%s' "$key" | agent_ssh_add -
            done
          '';
        }
      );
    in
    {
      options.programs.pass-ssh = {
        user = lib.mkOption {
          type = lib.types.str;
          description = "The user whose ssh-agent gets the keys.";
        };
        agentSocket = lib.mkOption {
          type = lib.types.str;
          description = "That agent's socket, relative to the user's runtime directory.";
        };
      };

      config.environment.systemPackages = [ pass-ssh ];
    };
}
