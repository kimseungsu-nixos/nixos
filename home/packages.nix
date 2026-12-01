{ pkgs, rosEnv, colconRos2, antigravity, ... }:
let
  # Puts an image on the clipboard as PNG and BMP (Wine programs paste the BMP).
  copyImage = pkgs.callPackage ./copy-image { };
in
{
  # Bash loads the ROS 2 completion hook on the first completion request.
  xdg.dataFile."bash-completion/completions/ros2".source =
    "${rosEnv}/share/ros2cli/environment/ros2-argcomplete.bash";

  # User-level GUI applications.
  home.packages = with pkgs; [
    kdePackages.kate
    vscode
    (import ../packages/antigravity.nix { inherit pkgs antigravity; })
    # Rust toolchain and editor integration.
    rustc
    cargo
    rustfmt
    clippy
    rust-analyzer
    brave
    spotify
    vlc
    rosEnv
    colconRos2
    # Toolchain for building ROS packages with colcon and CMake.
    cmake
    gnumake
    stdenv.cc
    kicad
    # Arduino IDE always runs as root through sudo; the desktop entry calls
    # this same arduino-ide binary, so menu launches are covered too.
    # Xwayland rejects root clients, so Electron talks to Wayland directly.
    # HOME is kept: with a fresh /root profile the IDE segfaults on start.
    (symlinkJoin {
      name = "arduino-ide-sudo";
      paths = [ arduino-ide ];
      postBuild = ''
        rm "$out/bin/arduino-ide"
        cat > "$out/bin/arduino-ide" <<EOF
        #!${runtimeShell}
        exec /run/wrappers/bin/sudo \
          --preserve-env=HOME,WAYLAND_DISPLAY,XDG_RUNTIME_DIR,DBUS_SESSION_BUS_ADDRESS,XMODIFIERS,GTK_IM_MODULE,QT_IM_MODULE \
          ${arduino-ide}/bin/arduino-ide --no-sandbox --ozone-platform=wayland --enable-wayland-ime "\$@"
        EOF
        chmod +x "$out/bin/arduino-ide"
      '';
    })
    xwayland-satellite
    alsa-utils
    brightnessctl
    ffmpeg
    mpc
    wireplumber
    grim
    slurp
    wl-clipboard
    copyImage
    (writeShellScriptBin "screenshot-region" ''
      set -eu
      output_dir="$HOME/Pictures/Screenshots"
      mkdir -p "$output_dir"
      geometry="$(slurp)"
      [ -n "$geometry" ] || exit 0
      image="$output_dir/screenshot-$(date +%Y%m%d-%H%M%S).png"
      grim -g "$geometry" "$image"
      ${copyImage}/bin/copy-image "$image"
    '')
  ];
}
