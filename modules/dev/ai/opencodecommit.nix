{
  flake.modules.homeManager.opencodecommit =
    { pkgs, ... }:
    let
      # Generates a commit message from the staged diff with `opencode run`.
      # By default tries each free OpenCode Zen model (`opencode/*-free`)
      # until one succeeds; pin one with OPENCODECOMMIT_MODEL=provider/model
      # (see `opencode models`).
      opencodecommit = pkgs.writeShellApplication {
        name = "opencodecommit";
        runtimeInputs = [
          pkgs.git
          pkgs.gnugrep
          pkgs.jq
        ];
        text = ''
          if git diff --cached --quiet; then
            echo "opencodecommit: nothing staged" >&2
            exit 1
          fi

          # A dedicated agent that may only read files: the diff arrives on
          # stdin. `read` stays allowed because the free OpenCode Zen models
          # answer a request with no tools at all with `provider.free-limit`.
          # Not the built-in `plan` agent: opencode injects a "You are in Plan
          # mode" message into its sessions, which makes the model answer a
          # second time with chatter instead of the commit message. A private
          # server is required for this per-invocation config to apply.
          export OPENCODE_CONFIG_CONTENT='{"agents":{"commit":{"description":"Writes a commit message for a diff; read-only.","mode":"primary","permissions":[{"action":"*","resource":"*","effect":"deny"},{"action":"read","resource":"*","effect":"allow"}]}}}'

          prompt="Write a git commit message for the staged diff on stdin.
          Use Conventional Commits (type(scope): summary), imperative mood.
          Follow git line-length conventions: subject at most 72 characters
          (aim for 50), then a blank line before any body, with body lines
          hard-wrapped at 72 characters. Add a short body only if the change
          needs explaining. Match the style of these recent commits:
          $(git log --format=%s -n 10 2>/dev/null || true)

          Output only the commit message, no code fences or commentary."

          if [ -n "''${OPENCODECOMMIT_MODEL:-}" ]; then
            models=("$OPENCODECOMMIT_MODEL")
          else
            model_list=$(opencode models --standalone)
            mapfile -t models < <(printf '%s\n' "$model_list" | grep '^opencode/.*-free$')
          fi

          if [ "''${#models[@]}" -eq 0 ]; then
            echo "opencodecommit: no free OpenCode models available; set OPENCODECOMMIT_MODEL=provider/model" >&2
            exit 1
          fi

          diff=$(git diff --cached)
          for model in "''${models[@]}"; do
            echo "opencodecommit: using $model" >&2
            run_status=0
            out=$(printf '%s\n' "$diff" | opencode run --standalone --format json --agent commit -m "$model" "$prompt") || run_status=$?

            err_type=$(printf '%s\n' "$out" | jq -rs 'map(select(.type == "error"))[0].error.type // empty')
            if [ -n "$err_type" ]; then
              err_msg=$(printf '%s\n' "$out" | jq -rs 'map(select(.type == "error"))[0].error.message')
              echo "opencodecommit: $model: $err_type: $err_msg" >&2
              # The free quota is per account, so every other free model fails too.
              if [ "$err_type" = "provider.free-limit" ]; then
                echo "opencodecommit: free quota exhausted; set OPENCODECOMMIT_MODEL=provider/model" >&2
                exit 1
              fi
              continue
            fi
            if [ "$run_status" -ne 0 ]; then
              echo "opencodecommit: $model: opencode run exited with $run_status" >&2
              continue
            fi

            # Each text block is a separate event; a model may draft the
            # message, call a tool, then repeat it. Keep only the last block.
            if msg=$(printf '%s\n' "$out" |
              jq -ers '[.[] | select(.type == "text") | .part.text] | last | select(. != null and test("\\S"))'); then
              if git commit -e -m "$msg"; then
                exit 0
              else
                status=$?
                printf '\nopencodecommit: commit failed; generated message:\n%s\n' "$msg" >&2
                exit "$status"
              fi
            fi
            echo "opencodecommit: $model failed" >&2
          done

          echo "opencodecommit: no model succeeded" >&2
          exit 1
        '';
      };
    in
    {
      home.packages = [ opencodecommit ];
    };
}
