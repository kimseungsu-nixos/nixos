# FRC 2026 tools from frc-nix (season/2026) and a dedicated WPILib 2026 VS Code launcher
# with the vscode-wpilib extension installed in an isolated profile.
{ pkgs, frc-nix, ... }:
let
  system = pkgs.stdenv.hostPlatform.system;
  frcPkgs = frc-nix.packages.${system};

  wpilibVscode2026 = pkgs.writeShellApplication {
    name = "wpilibcode2026";
    text = ''
      user_data_dir="$HOME/.config/WPILib-VSCode-2026"
      extensions_dir="$HOME/.local/share/wpilib-vscode-2026/extensions"
      mkdir -p "$user_data_dir" "$extensions_dir"

      # Keep only the current Nix-managed vscode-wpilib symlink while leaving
      # user-installed extensions in this directory untouched.
      for existing in "$extensions_dir"/wpilibsuite.vscode-wpilib-*; do
        if [ -L "$existing" ]; then
          rm -f "$existing"
        fi
      done
      for ext in "${frcPkgs.vscode-wpilib}/share/vscode/extensions"/*; do
        ln -sfn "$ext" "$extensions_dir/$(basename "$ext")"
      done

      exec "${pkgs.vscode}/bin/code" \
        --user-data-dir "$user_data_dir" \
        --extensions-dir "$extensions_dir" \
        "$@"
    '';
  };
in
{
  home.packages = [
    # WPILib 2026 tools
    frcPkgs.datalogtool
    frcPkgs.glass
    frcPkgs.outlineviewer
    frcPkgs.pathweaver
    frcPkgs.roborioteamnumbersetter
    frcPkgs.robotbuilder
    frcPkgs.shuffleboard
    frcPkgs.smartdashboard
    frcPkgs.sysid
    frcPkgs.wpical
    frcPkgs.wpilib-utility

    # 3rd-party FRC 2026 tools
    frcPkgs.advantagescope
    frcPkgs.choreo
    frcPkgs.elastic-dashboard
    frcPkgs.pathplanner

    # Dedicated WPILib 2026 VS Code launcher
    wpilibVscode2026
  ];

  xdg.desktopEntries.wpilibcode2026 = {
    name = "WPILib VS Code 2026";
    comment = "Visual Studio Code with WPILib 2026 extension";
    exec = "wpilibcode2026 %F";
    icon = "${frc-nix}/pkgs/wpilib/wpilib_logo.svg";
    categories = [ "Development" "IDE" ];
    terminal = false;
  };
}
