{ pkgs, lib, ... }:

let
  # 26.05 ships rpi-imager 2.0.9, which crashes at startup (QML "QQmlApplicationEngine failed
  # to load component": missing Material import, nixpkgs#529793). Fixed upstream after 2.0.9;
  # drop the patch when nixpkgs has >= 2.0.10.
  rpiImagerPatched = pkgs.rpi-imager.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      (pkgs.fetchpatch {
        name = "add-material-import.patch";
        url = "https://github.com/raspberrypi/rpi-imager/commit/a4a2d3f402c20daf76a15d18acb22f6be6810b35.patch";
        hash = "sha256-n0AwancP8oY/sUUQtmuznfgeYkf+eXrHC1uzx41OclE=";
      })
    ];
  });

  # Imager has to write raw block devices, so it always starts as root: `rpi-imager` (and the
  # menu entry, whose Exec is plain `rpi-imager`) goes through pkexec, passing the Wayland
  # session variables on so the root process can show its window.
  rpiImager = pkgs.symlinkJoin {
    name = "rpi-imager-root";
    paths = [ rpiImagerPatched ];
    postBuild = ''
      rm $out/bin/rpi-imager
      cat > $out/bin/rpi-imager <<'EOF'
      #!${pkgs.runtimeShell}
      if [ "$(id -u)" = 0 ]; then
        exec ${rpiImagerPatched}/bin/rpi-imager "$@"
      fi
      exec /run/wrappers/bin/pkexec env \
        WAYLAND_DISPLAY="$WAYLAND_DISPLAY" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" \
        DISPLAY="$DISPLAY" XAUTHORITY="$XAUTHORITY" \
        ${rpiImagerPatched}/bin/rpi-imager "$@"
      EOF
      chmod +x $out/bin/rpi-imager
    '';
  };

  ventoy = pkgs.ventoy-full-gtk;
  ventoyData = "${ventoy}/share/ventoy";
  ventoyGtk3 = pkgs.writeShellApplication {
    name = "ventoy-gtk3-wayland";
    runtimeInputs = ventoy.buildInputs;
    text = ''
      if [[ $# != 1 || $1 != /* || ! -S $1 ]]; then
        printf '%s\n' "Ventoy needs a Wayland display socket." >&2
        exit 1
      fi

      export GDK_BACKEND=wayland
      export WAYLAND_DISPLAY="$1"
      cd ${ventoyData}
      exec ./tool/${pkgs.stdenv.hostPlatform.parsed.cpu.name}/Ventoy2Disk.gtk3
    '';
  };
  ventoyGui = pkgs.writeShellApplication {
    name = "ventoy-gui";
    text = ''
      # The stock launcher forces X11 in Wayland sessions and forwards the full
      # environment to pkexec. Give the native GTK frontend only the display socket.
      display="''${WAYLAND_DISPLAY:-}"
      if [[ -z "$display" ]]; then
        exec ${ventoy}/bin/ventoy-gui "$@"
      fi
      if [[ "$display" != /* ]]; then
        display="''${XDG_RUNTIME_DIR:?Ventoy needs XDG_RUNTIME_DIR}/$display"
      fi
      if [[ $EUID == 0 ]]; then
        exec ${lib.getExe ventoyGtk3} "$display"
      fi
      exec /run/wrappers/bin/pkexec ${lib.getExe ventoyGtk3} "$display"
    '';
  };
  ventoyWithWayland = pkgs.symlinkJoin {
    name = "ventoy-with-wayland";
    paths = [ ventoy ];
    postBuild = ''
      ln -sfn ${lib.getExe ventoyGui} "$out/bin/ventoy-gui"
    '';
  };

  fjGitCredential = pkgs.writers.writePython3Bin "fj-git-credential" {
    flakeIgnore = [ "E501" ];
  } ''
    import json
    import os
    import subprocess
    import sys
    from datetime import datetime, timedelta, timezone

    REAL_FJ = "${pkgs.forgejo-cli}/bin/fj"


    def is_expiring(entry):
        if entry.get("type") != "OAuth":
            return False
        exp = entry.get("expires_at")
        if not isinstance(exp, list) or len(exp) < 9:
            return False
        try:
            year, ordinal, hour, minute, second, nano, off_h, off_m, off_s = exp[:9]
            tz = timezone(timedelta(hours=off_h, minutes=off_m, seconds=off_s))
            base = datetime(year, 1, 1, hour, minute, second, nano // 1000, tzinfo=tz)
            dt = base + timedelta(days=ordinal - 1)
            return dt <= datetime.now(timezone.utc) + timedelta(seconds=60)
        except Exception:
            return False


    def load_keys(path):
        try:
            with open(path, "r", encoding="utf-8") as f:
                return json.load(f)
        except Exception:
            return {}


    def lookup_host(data, host):
        hosts = data.get("hosts")
        if not isinstance(hosts, dict):
            return None, None
        aliases = data.get("aliases") if isinstance(data.get("aliases"), dict) else {}
        candidates = [host, host.lower()]
        for key in list(candidates):
            alias_target = aliases.get(key)
            if isinstance(alias_target, str):
                candidates.append(alias_target)
        for key in candidates:
            if key in hosts and isinstance(hosts[key], dict):
                return key, hosts[key]
        return None, None


    def main():
        action = sys.argv[1] if len(sys.argv) > 1 else ""
        if action != "get":
            return 0

        req = {}
        for line in sys.stdin:
            line = line.rstrip("\r\n")
            if not line:
                break
            if "=" in line:
                k, v = line.split("=", 1)
                req[k] = v

        protocol = req.get("protocol", "")
        host = req.get("host", "")
        if protocol not in ("http", "https") or not host:
            return 0

        data_home = os.environ.get("XDG_DATA_HOME") or os.path.join(
            os.path.expanduser("~"), ".local", "share"
        )
        keys_path = os.path.join(data_home, "forgejo-cli", "keys.json")
        if not os.path.isfile(keys_path):
            return 0

        data = load_keys(keys_path)
        matched_host, entry = lookup_host(data, host)
        if not entry:
            return 0

        if is_expiring(entry) and entry.get("refresh_token"):
            try:
                subprocess.run(
                    [REAL_FJ, "whoami", "-H", matched_host],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=15,
                    check=False,
                )
            except Exception:
                pass
            data = load_keys(keys_path)
            _, entry = lookup_host(data, host)
            if not entry:
                return 0

        token = entry.get("token")
        if not token:
            return 0

        username = req.get("username") or "oauth2"
        sys.stdout.write(f"protocol={protocol}\n")
        sys.stdout.write(f"host={host}\n")
        sys.stdout.write(f"username={username}\n")
        sys.stdout.write(f"password={token}\n")
        return 0


    if __name__ == "__main__":
        sys.exit(main())
  '';

  fjWrapped = pkgs.writeShellApplication {
    name = "fj";
    text = ''
      shared_data_home="/home/linux/.local/share"
      shared_fj_dir="$shared_data_home/forgejo-cli"

      if [[ $EUID == 0 && -d /home/linux ]]; then
        if [[ -z "''${XDG_DATA_HOME:-}" || "$XDG_DATA_HOME" == "/root/.local/share" ]]; then
          export XDG_DATA_HOME="$shared_data_home"
        fi
        # shellcheck disable=SC2329
        fix_owner() {
          if [[ -e "$shared_fj_dir" ]]; then
            chown -R linux:users "$shared_fj_dir" 2>/dev/null || true
            if [[ -f "$shared_fj_dir/keys.json" ]]; then
              chmod 0600 "$shared_fj_dir/keys.json" 2>/dev/null || true
            fi
          fi
        }
        trap fix_owner EXIT

        rc=0
        if [[ $# -ge 2 && "$1" == "auth" && "$2" == "git-credential" ]]; then
          shift 2
          ${lib.getExe fjGitCredential} "$@" || rc=$?
        else
          ${lib.getExe pkgs.forgejo-cli} "$@" || rc=$?
        fi
        exit "$rc"
      fi

      if [[ $# -ge 2 && "$1" == "auth" && "$2" == "git-credential" ]]; then
        shift 2
        exec ${lib.getExe fjGitCredential} "$@"
      fi
      exec ${lib.getExe pkgs.forgejo-cli} "$@"
    '';
  };

  forgejoCliWrapped = pkgs.symlinkJoin {
    name = "forgejo-cli-wrapped";
    paths = [ pkgs.forgejo-cli ];
    postBuild = ''
      ln -sfn ${lib.getExe fjWrapped} "$out/bin/fj"
    '';
  };
in
{
  # VS Code >= 1.122 moved ripgrep into a platform-specific directory.
  # Keep the 26.05 package's system-ripgrep replacement working until its
  # generic builder catches up; the substitution is a no-op once fixed upstream.
  nixpkgs.overlays = [
    (_final: prev: {
      vscode = prev.vscode.overrideAttrs (old: {
        postPatch = if lib.versionAtLeast old.version "1.122.0" then
          lib.replaceStrings
            [ "@vscode/ripgrep/bin/rg" ]
            [ "@vscode/ripgrep-universal/bin/linux-x64/rg" ]
            old.postPatch
        else old.postPatch;
      });
    })
  ];

  programs.firefox.enable = true;

  # Claude Desktop (official Linux beta, unfree).
  programs.claude-desktop.enable = true;

  # Oh My Pi terminal coding agent (command: omp).
  programs.omp.enable = true;

  # OBS Studio (screen recording / streaming), with the virtual camera module.
  programs.obs-studio.enable = true;

  # Studica Titan Config & Update App (udev rules for 0483:5740 / df11, dfu-util).
  programs.titan-config.enable = true;

  # Packages and system integration from nix-packages.
  programs.kakaotalk.enable = true;
  programs.legacylauncher.enable = true;
  programs.zapret-gui.enable = true;

  # Register USB rules for DSView and Samsung Download Mode.
  services.udev.packages = [ pkgs.dsview pkgs.heimdall.udev ];

  # podman/distrobox for containers (WPILib VMX 2020 itself runs natively, see home/wpilib-vmx.nix).
  # hardware.graphics exposes Mesa at /run/opengl-driver, which distrobox bind-mounts into a container.
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    dockerSocket.enable = true;
  };
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    # OBS VA-API encoding and decoding on the Intel Iris Xe / Arc GPUs.
    extraPackages = [ pkgs.intel-media-driver ];
  };

  # Noctalia reads $TERMINAL; GLib/GIO apps use xdg-terminal-exec.
  environment.sessionVariables.TERMINAL = "ghostty";
  xdg.terminal-exec = {
    enable = true;
    settings.default = [ "com.mitchellh.ghostty.desktop" ];
  };
  # services.xserver.enable pulls in xterm by default.
  services.xserver.excludePackages = [ pkgs.xterm ];

  programs.gnome-disks.enable = true;
  # Nautilus uses UDisks/GVFS from modules/desktop.nix for removable media.
  programs.nautilus-open-any-terminal = {
    enable = true;
    terminal = "ghostty";
  };

  services.flatpak.enable = true;
  # Remove Sober from machines that ran the previous system installation job.
  systemd.services.remove-sober = {
    description = "Uninstall the legacy system Flatpak installation of Sober";
    wantedBy = [ "multi-user.target" ];
    unitConfig.ConditionPathExists = "!/var/lib/remove-sober/done";
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "remove-sober";
    };
    script = ''
      if [ -e /var/lib/flatpak/app/org.vinegarhq.Sober/current/active ]; then
        ${lib.getExe pkgs.flatpak} uninstall --system --noninteractive --assumeyes app/org.vinegarhq.Sober
      fi
      touch "$STATE_DIRECTORY/done"
    '';
  };

  # Ventoy is flagged insecure in nixpkgs: its prebuilt boot images and tools are binary blobs
  # that cannot be audited (https://github.com/NixOS/nixpkgs/issues/404663). Only Ventoy is
  # allowed through; any other insecure package is still refused.
  nixpkgs.config.allowInsecurePredicate = pkg: lib.hasPrefix "ventoy" (lib.getName pkg);

  # CLI tools and desktop file handlers. Other GUI apps live in home/packages.nix.
  environment.systemPackages = with pkgs; [
    wget
    git
    gh
    forgejoCliWrapped
    btop
    ghostty
    distrobox
    nodejs
    python3
    dsview
    pmbootstrap
    android-tools # adb and fastboot
    sshpass
    heimdall
    rpiImager   # Raspberry Pi Imager, always as root
    ventoyWithWayland
    nautilus
    file-roller
    loupe
    # Official 7-Zip backend. Keep unar for legacy Korean (CP949) ZIP filenames.
    _7zz
    zip
    unzip
    p7zip
    unrar
    unar
    ntfs3g
    dosfstools
    exfatprogs
  ];
}
