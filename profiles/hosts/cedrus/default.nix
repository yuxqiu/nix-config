{
  config,
  ...
}:

{
  configurations.nixos = {
    "cedrus" = {
      system = "x86_64-linux";
      stateVersion = "27.05";
      modules = [
        # base
        config.flake.modules.nixos.base
        config.flake.modules.nixos.console

        # hardware
        config.flake.modules.nixos.i2c

        config.flake.modules.nixos.graphics
        config.flake.modules.nixos.tuned
        config.flake.modules.nixos.bluetooth
        config.flake.modules.nixos.bolt
        config.flake.modules.nixos.thermald
        config.flake.modules.nixos.intel-lpmd
        config.flake.modules.nixos.fwupd

        # networking
        config.flake.modules.nixos.dns
        config.flake.modules.nixos.nm
        config.flake.modules.nixos.firewall
        config.flake.modules.nixos.opensnitch
        config.flake.modules.nixos.tailscale

        # security
        config.flake.modules.nixos.polkit
        config.flake.modules.nixos.hardening
        config.flake.modules.nixos.coredump
        config.flake.modules.nixos.usbguard
        config.flake.modules.nixos.bt-proximity-lock
        config.flake.modules.nixos.session-keyring
        # Wipes / at every boot; only the paths listed in `persistence` are kept.
        config.flake.modules.nixos.persistence

        # cli
        config.flake.modules.nixos.pass-ssh

        # services
        config.flake.modules.nixos.time
        config.flake.modules.nixos.earlyoom
        config.flake.modules.nixos.journald
        config.flake.modules.nixos.logind
        config.flake.modules.nixos.accounts-daemon
        config.flake.modules.nixos.udisks2
        config.flake.modules.nixos.upower
        config.flake.modules.nixos.ios
        config.flake.modules.nixos.libinput
        config.flake.modules.nixos.fprintd
        config.flake.modules.nixos.udev
        config.flake.modules.nixos.printing
        config.flake.modules.nixos.accessibility
        config.flake.modules.nixos.geoclue

        # gaming
        config.flake.modules.nixos.steam

        # virtualization
        config.flake.modules.nixos.docker

        # desktop
        config.flake.modules.nixos.pipewire
        config.flake.modules.nixos.dms
        config.flake.modules.nixos.niri
        config.flake.modules.nixos.xdg
        config.flake.modules.nixos.xremap
        config.flake.modules.nixos.localsend
        config.flake.modules.nixos.fluxcast
        config.flake.modules.nixos.gpu-screen-recorder
        config.flake.modules.nixos.cablegram
        config.flake.modules.nixos.nautilus

        # dev
        config.flake.modules.nixos.nix-ld
        config.flake.modules.nixos.man
        config.flake.modules.nixos.sshfs

        # user
        config.flake.modules.nixos.yuxqiu
        config.flake.modules.nixos.cedrus
      ];
      homeManager.users.yuxqiu = {
        stateVersion = "27.05";
        modules = [
          # base
          config.flake.modules.homeManager.base
          config.flake.modules.homeManager.sops-tools

          # cli
          config.flake.modules.homeManager.fzf
          config.flake.modules.homeManager.tldr
          config.flake.modules.homeManager.lig
          config.flake.modules.homeManager.session
          config.flake.modules.homeManager.bash
          config.flake.modules.homeManager.zsh
          config.flake.modules.homeManager.ssh
          config.flake.modules.homeManager.ssh-copy-id
          config.flake.modules.homeManager.ssh-agent
          config.flake.modules.homeManager.git
          config.flake.modules.homeManager.gh
          config.flake.modules.homeManager.jj
          config.flake.modules.homeManager.proton-pass-cli
          config.flake.modules.homeManager.ffmpeg

          # desktop
          config.flake.modules.homeManager.firefox
          config.flake.modules.homeManager.captive-browser
          config.flake.modules.homeManager.disktree
          config.flake.modules.homeManager.ghostty
          config.flake.modules.homeManager.dms
          config.flake.modules.homeManager.nautilus
          config.flake.modules.homeManager.fluxcast
          config.flake.modules.homeManager.gnome-calculator
          config.flake.modules.homeManager.fcitx5
          config.flake.modules.homeManager.file-roller
          config.flake.modules.homeManager.foliate
          config.flake.modules.homeManager.xcompose
          config.flake.modules.homeManager.handy
          config.flake.modules.homeManager.headup
          config.flake.modules.homeManager.cablegram
          config.flake.modules.homeManager.nogon
          config.flake.modules.homeManager.idescriptor
          config.flake.modules.homeManager.inkscape
          config.flake.modules.homeManager.libreoffice
          config.flake.modules.homeManager.livecaptions
          config.flake.modules.homeManager.localsend
          config.flake.modules.homeManager.loupe
          config.flake.modules.homeManager.mpv
          config.flake.modules.homeManager.niri
          config.flake.modules.homeManager.nix-bwrapper
          config.flake.modules.homeManager.obs
          config.flake.modules.homeManager.pinta
          config.flake.modules.homeManager.rnote
          config.flake.modules.homeManager.slack
          config.flake.modules.homeManager.snapshot
          config.flake.modules.homeManager.video-trimmer
          config.flake.modules.homeManager.zoom
          config.flake.modules.homeManager.pointer
          config.flake.modules.homeManager.quicksnip
          config.flake.modules.homeManager.sioyek
          config.flake.modules.homeManager.folio
          config.flake.modules.homeManager.stylix
          config.flake.modules.homeManager.gtk
          config.flake.modules.homeManager.qt
          config.flake.modules.homeManager.wayscriber
          config.flake.modules.homeManager.xdg
          config.flake.modules.homeManager.quillway

          # dev (ai)
          config.flake.modules.homeManager.agents
          config.flake.modules.homeManager.agentsview
          config.flake.modules.homeManager.herdr
          config.flake.modules.homeManager.geminicommit
          config.flake.modules.homeManager.opencodecommit
          config.flake.modules.homeManager.paseo

          # dev
          config.flake.modules.homeManager.review
          config.flake.modules.homeManager.editorconfig
          config.flake.modules.homeManager.languages
          config.flake.modules.homeManager.nvim
          # config.flake.modules.homeManager.zed
          config.flake.modules.homeManager.python
          config.flake.modules.homeManager.rust
          config.flake.modules.homeManager.go
          config.flake.modules.homeManager.c
          # config.flake.modules.homeManager.sage
          config.flake.modules.homeManager.bash-lang
          config.flake.modules.homeManager.latex
          config.flake.modules.homeManager.lua
          config.flake.modules.homeManager.markdown
          config.flake.modules.homeManager.nix-lang
          config.flake.modules.homeManager.toml
          config.flake.modules.homeManager.typst
          config.flake.modules.homeManager.typos
          config.flake.modules.homeManager.yaml
          config.flake.modules.homeManager.typescript
          config.flake.modules.homeManager.json
          config.flake.modules.homeManager.css
          config.flake.modules.homeManager.lean
          config.flake.modules.homeManager.hyperfine
          config.flake.modules.homeManager.poop
          config.flake.modules.homeManager.rex
          config.flake.modules.homeManager.flamegraph
          config.flake.modules.homeManager.tokei

          # hardware
          config.flake.modules.homeManager.zmk-studio

          # networking (home-manager)
          config.flake.modules.homeManager.nm
          config.flake.modules.homeManager.opensnitch
          config.flake.modules.homeManager.proton-vpn

          # security
          config.flake.modules.homeManager.usbguard

          # nix
          config.flake.modules.homeManager.nix
          config.flake.modules.homeManager.nix-index
          config.flake.modules.homeManager.nix-update
          config.flake.modules.homeManager.hydra-check
          config.flake.modules.homeManager.nh
          config.flake.modules.homeManager.os
          config.flake.modules.homeManager.any-nix-shell

          # sound
          config.flake.modules.homeManager.lowfi
          config.flake.modules.homeManager.easyeffects

          # virtualization (home-manager)
          config.flake.modules.homeManager.docker
          config.flake.modules.homeManager.distrobox
          config.flake.modules.homeManager.vm-run

          # fonts
          config.flake.modules.homeManager.fonts

          # services
          config.flake.modules.homeManager.printing

          # user
          config.flake.modules.homeManager.cedrus
        ];
      };
    };
  };
}
