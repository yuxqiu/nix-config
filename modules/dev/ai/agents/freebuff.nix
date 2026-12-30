{ inputs, ... }:
{
  flake-file.inputs.llm-agents-nix.url = "github:numtide/llm-agents.nix";

  flake.modules.homeManager.freebuff =
    { pkgs, ... }:
    let
      # Freebuff's PostHog analytics have no off switch: key, host and the
      # `prod` environment are compiled into the JS bundle Bun embeds in the
      # binary. The patch makes the one place that creates the PostHog
      # client pass `disabled: true`, which turns capture, identify, alias and
      # captureException into no-ops (posthog-core `wrap`/`sendImmediate`).
      # In 0.2.38 that place is
      # `function Zl(H,A){return new JJH(H,{...A,before_send:GyH()})}`, and
      # `before_send:GyH()` becomes `disabled:!0` padded with spaces: the
      # bundle must keep its byte length, since Bun finds it by offset.
      # Minified names change between releases, so the patch finds the
      # client class by its `getLibraryId` and fails the build unless the
      # bundle holds exactly one PostHog SDK (posthog-node) whose client is
      # constructed once, in that shape. Ads cannot be turned off
      # ("Ads cannot be turned off in Freebuff").
      freebuff =
        inputs.llm-agents-nix.packages.${pkgs.stdenv.hostPlatform.system}.freebuff.overrideAttrs
          (old: {
            nativeBuildInputs = old.nativeBuildInputs ++ [ pkgs.perl ];
            postPatch = ''
              perl -0777 -i -pe '
                sub fail { die "freebuff.nix: @_; update the PostHog patch\n" }
                my @sdks = /getLibraryId\(\)\{return"(posthog-[a-z-]+)"\}/g;
                fail "expected one PostHog SDK (posthog-node), found [@sdks]"
                  unless "@sdks" eq "posthog-node";
                my ($client) = /([\w\$]+)=class \1 extends [\w\$]+\{getLibraryId\(\)\{return"posthog-node"\}/;
                fail "posthog-node client class not found" unless defined $client;
                my $constructions = () = /(?<![\w\$])new \Q$client\E\(/g;
                fail "expected the PostHog client constructed once, found $constructions"
                  unless $constructions == 1;
                my $patched = 0 + s{((?<![\w\$])new \Q$client\E\([\w\$]+,\{\.\.\.[\w\$]+,)(before_send:[\w\$]+\(\))(\}\))}
                                   {$1 . "disabled:!0" . (" " x (length($2) - 11)) . $3}ge;
                fail "PostHog client construction not in the expected shape" unless $patched == 1;
              ' freebuff
            '';
          });
    in
    {
      persistence.directories = [
        # login, settings, analytics id, per-project chat logs
        ".config/manicode"
        # bring-your-own-key provider connections
        ".config/freebuff"
      ];
      home.packages = [ freebuff ];
    };
}
