{
  description = "Alex-bot Discord Bot";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        alex-bot = pkgs.callPackage ./nix/package.nix { };

        db-status = pkgs.writeShellScriptBin "db-status" ''
          export PGDATA="''${PGDATA:-$PWD/.direnv/db}"
          ${pkgs.postgresql}/bin/pg_isready -h "$PGDATA" "$@"
        '';

        db-start = pkgs.writeShellScriptBin "db-start" ''
          export PGDATA="''${PGDATA:-$PWD/.direnv/db}"
          export PGPORT="''${PGPORT:-5432}"
          if [ ! -d "$PGDATA" ]; then
            echo "⚙️ Initializing new database in $PGDATA..."
            ${pkgs.postgresql}/bin/initdb "$PGDATA" --auth=trust > /dev/null
          fi
          ${pkgs.postgresql}/bin/pg_ctl -D "$PGDATA" -l "$PGDATA/postgres.log" -o "-k $PGDATA -p $PGPORT" start

          # Ensure the alexbot and app roles and databases exist
          for user in alexbot app; do
            if ! ${pkgs.postgresql}/bin/psql -h "$PGDATA" -p "$PGPORT" -tAc "SELECT 1 FROM pg_roles WHERE rolname='$user'" | grep -q 1; then
              echo "👤 Creating '$user' role..."
              ${pkgs.postgresql}/bin/createuser -h "$PGDATA" -p "$PGPORT" -s "$user"
            fi
            if ! ${pkgs.postgresql}/bin/psql -h "$PGDATA" -p "$PGPORT" -lqt | cut -d \| -f 1 | grep -qw "$user"; then
              echo "📦 Creating '$user' database..."
              ${pkgs.postgresql}/bin/createdb -h "$PGDATA" -p "$PGPORT" -O "$user" "$user"
            fi
          done
        '';

        db-stop = pkgs.writeShellScriptBin "db-stop" ''
          export PGDATA="''${PGDATA:-$PWD/.direnv/db}"
          ${pkgs.postgresql}/bin/pg_ctl -D "$PGDATA" stop "$@"
        '';
      in
      {
        packages = {
          default = alex-bot;
          inherit alex-bot;
        };

        apps.default = {
          type = "app";
          program = "${alex-bot}/bin/alex-bot";
        };

        devShells.default = pkgs.mkShell {
          packages = [
            alex-bot.pythonEnv
            pkgs.ffmpeg
            pkgs.libopus
            pkgs.ruff
            pkgs.basedpyright
            pkgs.python3Packages.debugpy
            pkgs.postgresql
            db-status
            db-start
            db-stop
          ];
          shellHook = ''
            export LD_LIBRARY_PATH="${pkgs.libopus}/lib:$LD_LIBRARY_PATH"
            export PYTHONPATH="${alex-bot.pythonEnv}/${alex-bot.pythonEnv.sitePackages}:$PYTHONPATH"
            export PGDATA="$PWD/.direnv/db"
            export DATABASE_URL="postgresql://alexbot@localhost:5432/alexbot"

            if ${pkgs.postgresql}/bin/pg_isready -h "$PGDATA" -t 0 -q; then
              echo "✅ Database is running"
            else
              echo "ℹ️ Database is stopped (run 'db-start' to start it)"
            fi
          '';
        };
      }
    )
    // {
      nixosModules.default = import ./nix/module.nix { inherit self; };
    };
}
