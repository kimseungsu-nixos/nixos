{
  description = "linux NixOS system";

  inputs = {
    # Matches system.stateVersion in configuration.nix.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # Hancom Office 2020 (private repo fetched with the configured GitHub credentials). Only the
    # package definition lives there; the installer is downloaded by the build from a pinned URL.
    # It brings its own nixpkgs pins for 19.09 libraries.
    hnc2020.url = "git+https://github.com/kimseungsu-zzz/nixos-HNC2020";

    # The NixOS 26.05 ChatGPT package is macOS-only.
    nixpkgs-chatgpt.url = "tarball+https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";

    # Claude Desktop (official Linux beta from Anthropic's apt repo, packaged for Nix).
    claude-desktop.url = "github:poeck/claude-desktop-nix-flake";

    # Oh My Pi coding agent; keep upstream's toolchain pins for its native build.
    # Pinned: 37de435f fails to build ("Multiple files share the same output path"
    # in compile-binary.ts, tui widgets/painters input.ts both emit input-*.js).
    omp.url = "github:can1357/oh-my-pi/57771ae562b9345e0579bceb2d68d585e3e6927e";

    # Zen Browser, packaged for Nix with a Home Manager module.
    zen-browser = {
      url = "github:0xc000022070/zen-browser-flake";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    # Complete desktop shell for the Niri session (bar, launcher, notifications, controls).
    noctalia.url = "github:noctalia-dev/noctalia/cachix";

    # Private monorepo: Titan Config, KakaoTalk, and other packages and NixOS
    # modules. Fetched over HTTPS with the gh credentials, like the other private inputs.
    nix-packages = {
      url = "git+https://github.com/kimseungsu-zzz/nix-packages";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # WPILib VMX 2020 archive: the FHS runtime package for the tree WPILibInstaller-Avalonia installs.
    nix-frc2020-vmx = {
      url = "git+https://codeberg.org/kimseungsu-zzz/VMX-WPILib-2020-Archive.git?dir=nix-frc2020-vmx";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # ROS packages use the nixpkgs revision tested by the ROS overlay.
    nix-ros-overlay.url = "github:lopsided98/nix-ros-overlay/master";

    # Colcon extension for cross-compiling, SFTP upload, and remote SSH deploy scripts.
    colcon-deploy = {
      url = "github:KimSeungSu-WorldSkills/colcon-deploy";
      flake = false;
    };

    # PR #547 adds kernel input emulation for Niri; pin the patch revision.
    lan-mouse-niri = {
      url = "github:Manueloccorso/lan-mouse/a2dcf4dd940ef5d5fdda4d846b52c3001c3c37b4";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Home Manager desktop and application configuration.
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, hnc2020, nix-packages, nix-frc2020-vmx, nix-ros-overlay, colcon-deploy, lan-mouse-niri, nixpkgs-chatgpt, claude-desktop, omp, zen-browser, noctalia, home-manager, ... }:
  let
    rosPkgs = nix-ros-overlay.legacyPackages.x86_64-linux;
    ros = rosPkgs.rosPackages.lyrical;
    inherit (nix-ros-overlay.inputs.nixpkgs.legacyPackages.x86_64-linux) lib makeWrapper python3 symlinkJoin;
    colconPyPkgs = rosPkgs.colcon.pythonModule.pkgs;
    colconDeploy = colconPyPkgs.buildPythonPackage {
      pname = "colcon-deploy";
      version = "0.1.0";
      src = colcon-deploy;
      pyproject = true;
      build-system = [ colconPyPkgs.setuptools ];
      dependencies = [
        colconPyPkgs.colcon-core
        colconPyPkgs.paramiko
        colconPyPkgs.pyyaml
      ];
      doCheck = false;
    };
    colconWithDeploy = rosPkgs.colcon.withExtensions [ colconDeploy ];
    rosboard = ros.buildRosPackage {
      pname = "ros-lyrical-rosboard";
      version = "1.3.1";
      src = (builtins.fetchTree {
        type = "github";
        owner = "dheera";
        repo = "rosboard";
        # Includes the NumPy 2 PointCloud2 fix.
        rev = "4407d8e629e35e26547bbf8f9f62bb29e7606614";
      }).outPath;
      buildType = "ament_python";
      propagatedBuildInputs = [
        ros.rclpy
        ros.rosidl-runtime-py
      ] ++ (with ros.python3Packages; [ numpy pillow psutil tornado ]);

      postInstall = ''
        cp -r launch "$out/share/rosboard/"
        test -x "$out/lib/rosboard/rosboard_node"
        test -f "$out/share/ament_index/resource_index/packages/rosboard"
        test -f "$out/${ros.python3.sitePackages}/rosboard/html/index.html"
      '';
    };
    rosPaths = with ros; [
      desktop
      rmw-cyclonedds-cpp
      ros2-control
      ros2-controllers
      hardware-interface
      controller-manager
      pluginlib
      rclcpp-lifecycle
      gpio-controllers
    ];
    rosEnv = (ros.buildEnv { paths = rosPaths ++ [ rosboard ]; }).overrideAttrs ({ postFixup ? "", ... }: {
      postFixup = postFixup + ''
        # RViz uses OGRE's GLX renderer, which needs an X11 window from Qt.
        wrapProgram "$out/bin/rviz2" --set QT_QPA_PLATFORM xcb

        # ROS launch and ros2 run use the package executable in lib/rviz2.
        rvizLibDir="$out/lib/rviz2"
        if [ -L "$rvizLibDir" ]; then
          rvizLibSource="$(readlink -f "$rvizLibDir")"
          rm "$rvizLibDir"
          mkdir "$rvizLibDir"
          # Keep the new directory writable so wrapProgram can replace its entry.
          cp -rs "$rvizLibSource/." "$rvizLibDir/"
        fi
        wrapProgram "$rvizLibDir/rviz2" --set QT_QPA_PLATFORM xcb
      '';
    });
    rosUnderlay = ros.buildEnv {
      underlay = true;
      paths = [ colconWithDeploy ros.ament-cmake-core ros.python-cmake-module ] ++ rosPaths;
      # Colcon chains the underlay into each workspace's generated setup scripts.
      postBuild = ''
        cat > "$out/local_setup.sh" <<'EOF'
        _nix_ros_append() {
          eval '_nix_ros_path=''${'"$1"'-}'
          case ":$_nix_ros_path:" in
            *":$2:"*) ;;
            *) export "$1=''${_nix_ros_path:+$_nix_ros_path:}$2" ;;
          esac
        }

        _nix_ros_append PATH @out@/bin
        _nix_ros_append AMENT_PREFIX_PATH @out@
        _nix_ros_append CMAKE_PREFIX_PATH @out@
        _nix_ros_append LD_LIBRARY_PATH @out@/lib
        _nix_ros_append PYTHONPATH @out@/${python3.sitePackages}
        _nix_ros_append ROS_PACKAGE_PATH @out@/share
        _nix_ros_append GZ_CONFIG_PATH @out@/share/gz
        export ROS_DISTRO=${ros.ros-environment.rosDistro}
        export ROS_VERSION=${toString ros.ros-environment.rosVersion}
        export ROS_PYTHON_VERSION=${lib.versions.major python3.version}
        unset -f _nix_ros_append
        unset _nix_ros_path
        EOF
        substituteInPlace "$out/local_setup.sh" --replace-fail @out@ "$out"
        ln -sfn local_setup.sh "$out/local_setup.bash"
        ln -sfn local_setup.sh "$out/local_setup.zsh"
      '';
    };
    rosDevShell = nix-ros-overlay.devShells.x86_64-linux.example-ros2-desktop-lyrical.overrideAttrs (_: {
      nativeBuildInputs = [ rosUnderlay ];
    });
    colconRos2 = rosDevShell.stdenv.mkDerivation {
      name = "colcon-ros2";
      nativeBuildInputs = rosDevShell.nativeBuildInputs ++ [ makeWrapper ];
      inherit (rosDevShell) buildInputs;
      buildCommand = ''
        # Keep the ROS development shell's toolchain and dependency paths local to colcon.
        wrapperArgs=(--prefix PATH : "$PATH")
        for var in CMAKE_PREFIX_PATH CMAKE_INCLUDE_PATH CMAKE_LIBRARY_PATH \
            NIXPKGS_CMAKE_PREFIX_PATH PKG_CONFIG_PATH; do
          wrapperArgs+=(--suffix "$var" : "''${!var-}")
        done
        makeWrapper "$(command -v colcon)" "$out/bin/colcon" \
          "''${wrapperArgs[@]}" \
          --suffix NIX_CFLAGS_COMPILE ' ' "''${NIX_CFLAGS_COMPILE-}" \
          --suffix NIX_LDFLAGS ' ' "''${NIX_LDFLAGS-}"
      '';
    };
  in {
    packages.x86_64-linux.lan-mouse-niri = import ./packages/lan-mouse.nix {
      inherit lan-mouse-niri;
      system = "x86_64-linux";
    };
    packages.x86_64-linux.buildroot = import ./packages/buildroot.nix {
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    };
    packages.x86_64-linux.colcon-ros2 = colconRos2;
    packages.x86_64-linux.rosboard = rosboard;
    packages.x86_64-linux.ros2 = symlinkJoin {
      name = "ros2-lyrical";
      paths = [ rosEnv colconRos2 ];
    };
    devShells.x86_64-linux.ros2 = rosDevShell;

    # nixos-rebuild switch --flake .#linux
    # `nixos` is an alias: nixos-rebuild looks up the *current* hostname.
    nixosConfigurations = rec {
      linux = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./configuration.nix
          ({ lib, pkgs, ... }: {
            environment.systemPackages = [
              (import nixpkgs-chatgpt {
                system = pkgs.stdenv.hostPlatform.system;
                # The nixpkgs-chatgpt tarball pins an older nixpkgs, so an unfree
                # predicate here does not cover the metric name its new revision
                # assigns. Allow the package set it evaluates, not the name.
                config.allowUnfree = true;
              }).chatgpt
            ];
          })
          claude-desktop.nixosModules.default
          omp.nixosModules.default
          hnc2020.nixosModules.default
          nix-packages.nixosModules.titan-config
          nix-packages.nixosModules.kakaotalk
          nix-packages.nixosModules.legacylauncher
          nix-packages.nixosModules.zapret-gui
          home-manager.nixosModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              extraSpecialArgs =
                let
                  unstablePkgs = import nixpkgs-chatgpt {
                    system = "x86_64-linux";
                    config.allowUnfree = true;
                  };
                in {
                  # The 26.05 Antigravity CLI predates the current terminal client.
                  antigravityCli = unstablePkgs.antigravity-cli;
                  # deepseek-harness is not in 26.05; pull it from the pinned unstable channel.
                  deepseekHarness = unstablePkgs.deepseek-harness;
                  inherit nix-packages noctalia nix-frc2020-vmx rosEnv lan-mouse-niri colconRos2;
                };
              # An existing config file is moved aside instead of aborting
              # the activation.
              backupFileExtension = "hm-backup";
              sharedModules = [
                ./home/noctalia-ap-list.nix
                ./home/wpilib-vmx.nix
                ./home/lan-mouse.nix
                zen-browser.homeModules.beta
                noctalia.homeModules.default
              ];
              users.linux = import ./home.nix;
            };
          }
        ];
      };
      nixos = linux;
    };
  };
}
