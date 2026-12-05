{ nix-ros-overlay, colcon-deploy, rosboard-src, system ? "x86_64-linux" }:
let
  rosPkgs = nix-ros-overlay.legacyPackages.${system};
  ros = rosPkgs.rosPackages.lyrical;
  inherit (nix-ros-overlay.inputs.nixpkgs.legacyPackages.${system}) lib makeWrapper python3 symlinkJoin;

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
    src = rosboard-src;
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
    nav2-map-server
    nav2-planner
    nav2-navfn-planner
    nav2-controller
    nav2-mppi-controller
    dwb-core
    dwb-critics
    dwb-plugins
    nav2-rotation-shim-controller
    nav2-velocity-smoother
    nav2-lifecycle-manager
    nav2-msgs
    nav2-bt-navigator
    ros-gz-sim
    gz-ros2-control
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

  rosDevShell = nix-ros-overlay.devShells.${system}.example-ros2-desktop-lyrical.overrideAttrs (_: {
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
in
{
  inherit rosboard rosEnv rosDevShell colconRos2;
  ros2 = symlinkJoin {
    name = "ros2-lyrical";
    paths = [ rosEnv colconRos2 ];
  };
}
