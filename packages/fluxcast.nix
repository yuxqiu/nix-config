# FluxCast - streams the desktop to a TV over Miracast (Wi-Fi Display), with
# DLNA and Google Cast as fallbacks. Installed the way upstream's
# meta/install.sh does it: the sources under share/fluxcast, run by a wrapped
# interpreter. Upstream's pyproject.toml is not used: its version and the
# script entry points it names are out of date.
#
# PATH holds the tools the default paths call: NetworkManager's Wi-Fi Direct
# (gdbus, ip, iw, ping), portal or wf-recorder capture, PulseAudio-protocol audio
# (pactl) and the ffmpeg pipeline. dnsmasq is there for FluxCast's readiness
# check, which refuses to cast without it on PATH: it stands for the DHCP
# server NetworkManager runs when this laptop hosts the Wi-Fi Direct group, and
# NixOS's NetworkManager calls its own dnsmasq by store path. X11 capture
# (xrandr) is left out.
{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
  makeWrapper,
  wrapGAppsHook3,
  gobject-introspection,
  python3,
  gtk3,
  libayatana-appindicator,
  gst_all_1,
  pipewire,
  ffmpeg,
  wf-recorder,
  glib,
  dnsmasq,
  iproute2,
  iw,
  iputils,
  procps,
  pulseaudio,
  libnotify,
}:

let
  python = python3.withPackages (
    ps: with ps; [
      upnpclient
      pychromecast
      dbus-next
      pillow
      pystray
      pygobject3
      gst-python
      tkinter
    ]
  );
in
stdenvNoCC.mkDerivation rec {
  pname = "fluxcast";
  version = "0.3.1";

  src = fetchFromGitHub {
    owner = "IlyaP358";
    repo = "fluxcast";
    rev = "v${version}";
    hash = "sha256-+xvlaDh8kUjWXoz3gLkCkjDBhxjNjaGRqMRyvJlRb0U=";
  };

  nativeBuildInputs = [
    makeWrapper
    wrapGAppsHook3
    gobject-introspection
  ];

  # Typelibs (Gst, Gtk and AyatanaAppIndicator3 for the pystray tray) and
  # GStreamer plugins: pipewiresrc (portal capture), pulsesrc, x264enc,
  # mpegtsmux/voaacenc/vah264enc and rtpmp2tpay.
  buildInputs = [
    gtk3
    libayatana-appindicator
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
    gst_all_1.gst-plugins-bad
    gst_all_1.gst-plugins-ugly
    pipewire
  ];

  dontBuild = true;
  # wrapGAppsHook3 fills gappsWrapperArgs; the one wrapper below uses them.
  dontWrapGApps = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/share/fluxcast
    cp -r src/. $out/share/fluxcast/
    substituteInPlace $out/share/fluxcast/version.py \
      --replace-fail '__installed_version__ = "dev"' '__installed_version__ = "${version}"'

    install -Dm644 meta/fluxcast.desktop -t $out/share/applications
    install -Dm644 src/assets/flcast_logo_512x512.png \
      $out/share/icons/hicolor/512x512/apps/fluxcast.png

    runHook postInstall
  '';

  postFixup = ''
    makeWrapper ${lib.getExe python} $out/bin/fluxcast \
      "''${gappsWrapperArgs[@]}" \
      --prefix PATH : ${
        lib.makeBinPath [
          gst_all_1.gstreamer
          ffmpeg
          wf-recorder
          glib
          dnsmasq
          iproute2
          iw
          iputils
          procps
          pulseaudio
          libnotify
        ]
      } \
      --add-flags $out/share/fluxcast/main.py
  '';

  meta = {
    description = "Stream the Linux desktop to a TV over Miracast, DLNA or Google Cast";
    homepage = "https://github.com/IlyaP358/fluxcast";
    license = lib.licenses.gpl3Plus;
    mainProgram = "fluxcast";
    platforms = lib.platforms.linux;
  };
}
