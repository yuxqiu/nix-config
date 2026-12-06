{ inputs, ... }:
{
  flake.modules.nixos.dracaena =
    {
      config,
      ...
    }:
    let
      local = import "${inputs.nix-secrets}/dracaena.nix";
    in
    {
      # Xray's inbound. Its port is set in the `xray.json` secret
      # (secrets/dracaena.yaml), which Nix cannot read: change both together.
      networking.firewall.allowedTCPPorts = [ 443 ];

      environment.systemPackages = [ config.services.xray.package ];

      systemd.services.xray = {
        after = [
          "acme-${local.domain}.service"
          "warp-setup.service"
        ];
        requires = [ "acme-${local.domain}.service" ];
        wants = [ "warp-setup.service" ];
        serviceConfig = {
          SupplementaryGroups = [ "acme" ];
        };
      };
    };
}
