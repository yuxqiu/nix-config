{
  flake.modules.nixos.ficus =
    { config, ... }:
    {
      # Root's password, for console logins only: the USB serial console
      # (console.nix) and a screen and keyboard on the Pi. Over SSH root logs
      # in with keys only (nixos.sshd). The secret is a hash
      # (`mkpasswd -m yescrypt`).
      # Risk accepted: the hash is encrypted to the host's age key, which sits
      # on the unencrypted card, so a stolen card exposes the hash to offline
      # cracking; the password must be long and used nowhere else.
      sops.secrets.root-password.neededForUsers = true;
      users.users.root.hashedPasswordFile = config.sops.secrets.root-password.path;
    };
}
