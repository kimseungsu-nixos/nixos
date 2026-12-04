{
  description = "linux NixOS system";

  inputs = {
    # Matches system.stateVersion in configuration.nix.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # Unstable nixpkgs for packages missing or outdated in 26.05
    # (chatgpt, antigravity-cli, deepseek-harness).
    nixpkgs-unstable.url = "tarball+https://channels.nixos.org/nixos-unstable/nixexprs.tar.zst";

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

    # Private monorepo: Titan Config, KakaoTalk, Hancom Office 2020, and other packages
    # and NixOS modules. Fetched over HTTPS with the gh credentials.
    nix-packages = {
      url = "git+https://github.com/kimseungsu-nixos/nix-packages";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # WPILib VMX 2020 archive: the FHS runtime package for the tree WPILibInstaller-Avalonia installs.
    nix-frc2020-vmx = {
      url = "git+https://codeberg.org/kimseungsu-zzz/VMX-WPILib-2020-Archive.git?dir=nix-frc2020-vmx";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # FRC 2026 packages (WPILib tools, AdvantageScope, PathPlanner, Choreo, Elastic, vscode-wpilib).
    # Keep upstream's nixpkgs pin so all 2026 tool builds match tested versions.
    frc-nix.url = "github:frc4451/frc-nix/season/2026";

    # SolidCraft: Rust-native parametric 3D CAD application; keep upstream's nixpkgs pin for rustc version.
    solidcraft.url = "github:tangency-labs/solidcraft";

    # ROS packages use the nixpkgs revision tested by the ROS overlay.
    nix-ros-overlay.url = "github:lopsided98/nix-ros-overlay/master";

    # Colcon extension for cross-compiling, SFTP upload, and remote SSH deploy scripts.
    colcon-deploy = {
      url = "github:KimSeungSu-WorldSkills/colcon-deploy";
      flake = false;
    };

    # Includes the NumPy 2 PointCloud2 fix.
    rosboard = {
      url = "github:dheera/rosboard/4407d8e629e35e26547bbf8f9f62bb29e7606614";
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

  outputs = {
    nixpkgs,
    nixpkgs-unstable,
    nix-packages,
    nix-frc2020-vmx,
    frc-nix,
    solidcraft,
    nix-ros-overlay,
    colcon-deploy,
    rosboard,
    lan-mouse-niri,
    claude-desktop,
    omp,
    zen-browser,
    noctalia,
    home-manager,
    ...
  }:
  let
    system = "x86_64-linux";
    unstablePkgs = import nixpkgs-unstable {
      inherit system;
      config.allowUnfree = true;
    };
    ros2Bundle = import ./packages/ros2.nix {
      inherit nix-ros-overlay colcon-deploy system;
      rosboard-src = rosboard;
    };
  in {
    packages.${system} = {
      lan-mouse-niri = import ./packages/lan-mouse.nix {
        inherit lan-mouse-niri system;
      };
      buildroot = import ./packages/buildroot.nix {
        pkgs = nixpkgs.legacyPackages.${system};
      };
      inherit (ros2Bundle) colconRos2 rosboard ros2;
      colcon-ros2 = ros2Bundle.colconRos2;
    };
    devShells.${system}.ros2 = ros2Bundle.rosDevShell;

    # nixos-rebuild switch --flake .#linux
    # `nixos` is an alias: nixos-rebuild looks up the *current* hostname.
    nixosConfigurations = rec {
      linux = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [
          ./configuration.nix
          {
            environment.systemPackages = [ unstablePkgs.chatgpt ];
          }
          claude-desktop.nixosModules.default
          omp.nixosModules.default
          nix-packages.nixosModules.hnc2020
          nix-packages.nixosModules.titan-config
          nix-packages.nixosModules.kakaotalk
          nix-packages.nixosModules.legacylauncher
          nix-packages.nixosModules.zapret-gui
          home-manager.nixosModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              extraSpecialArgs = {
                # The 26.05 Antigravity CLI predates the current terminal client.
                antigravityCli = unstablePkgs.antigravity-cli;
                # deepseek-harness is not in 26.05; pull it from the pinned unstable channel.
                deepseekHarness = unstablePkgs.deepseek-harness;
                inherit (ros2Bundle) rosEnv colconRos2;
                inherit nix-packages noctalia nix-frc2020-vmx frc-nix solidcraft lan-mouse-niri;
              };
              # An existing config file is moved aside instead of aborting
              # the activation.
              backupFileExtension = "hm-backup";
              sharedModules = [
                ./home/noctalia-ap-list.nix
                ./home/wpilib-vmx.nix
                ./home/frc-2026.nix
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
