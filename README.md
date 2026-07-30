# Moodle dev/test environments

Personal toolkit for running multiple Moodle versions locally, both for
plugin/core development and for automated testing (phpunit/behat via
moodle-plugin-ci).

## Layout

- `run` - the `moodle` CLI (symlinked as `/usr/local/bin/moodle`)
- `phpmoodle/` - submodule, owns the dev image (`tuchsoft/phpmoodle`)
- `moodle-docker/` - submodule (`moodlehq/moodle-docker`), used for testing; kept pristine
- `local.yml` - copied into `moodle-docker/local.yml` by `moodle init`; bakes the CI toolchain
  (composer, node, moodle-plugin-ci) into the testing image via moodle-docker's own hook
- `zip/` - canonical Moodle version zips (`moodle-latest-<version>.zip`); the image build context
- `versions/<version>/` - ONE pristine, unzipped tree per version, derived from `zip/`. Read-only:
  used for PhpStorm indexing and as the seed source for testing instances. Never written to.
- `instances/<name>/` - per-instance state:
  - `config.env` - name, version, mode, port, db, browser, with-overlays, plugins
  - `override.yml` - that instance's generated plugin bind-mounts (dev only)
  - `www/` - testing only: a one-time copy of `versions/<version>/`, seeded on first `up`
    (keeps `versions/` pristine; this is the tree that gets `vendor/`, `config.php`, etc.)

## Concepts

- An instance is identified by a **name**, not a version. `moodle up <name> -v <version> -p <port>`
  creates it; the version is a stored property from then on, reused by every later command.
- Two worlds: **dev** (`tuchsoft/phpmoodle`, live plugin editing) and **testing**
  (`moodlehq/moodle-docker`, phpunit/behat/moodle-plugin-ci). Chosen once at creation via `-t`.
- `-P local:target` differs by world: dev = live bind mount; testing = one-shot copy at `up`,
  refreshed with `moodle sync <name>`.

## Common commands

```bash
moodle init                                      # first-time setup: submodules, zip/, versions/, instances/
moodle availablehost                             # show first available hostname from predefined list

moodle up main -v 502 -p 8080                    # plain dev instance
moodle up feat -v 502 -p 8081 -P ~/Progetti/local_x:local/x   # dev + live plugin bind
moodle up ci -v 502 -t -p 8580                   # testing instance
moodle up ci2 -v 502 -t -p 8581 --db mariadb --browser chrome --with faildump
moodle up ci3 -v 502 -t -p 8582 --with faildump,vnc  # watch behat tests via VNC

moodle ls                                        # list all instances
moodle down main                                 # stop (state kept)
moodle destroy feat                              # stop + remove containers/volumes/state

moodle exec main -- bash                         # shell into the webserver container
moodle moosh main -- course-list                 # dev only
moodle xdebug main                               # dev only

moodle sync ci -P ~/Progetti/local_x:local/x     # copy a plugin into a testing instance
moodle check ci local/x                          # static checks (phpcs/phpmd/mustache/...)
moodle test ci local/x local/y                   # phpunit + behat, one or more plugins
moodle js ci local/x
moodle fix ci local/x
moodle ci ci -- validate local/x                 # raw moodle-plugin-ci passthrough
```

Run `moodle help` for the full command list, or `moodle <command> -h` for a command's options.

## Notes

- Dev DB flavour (`--db pgsql|mysql|mariadb|mssql|oracle`) is a compose profile in
  `phpmoodle/docker-compose.yml`; `oracle` also selects the `-oracle` base image tag
  (see `phpmoodle/build.sh`), which compiles the `oci8` PHP extension - slower to build,
  and Oracle's client has historically weak arm64 (Apple Silicon) support. Non-oracle flavours
  are unaffected and stay on the fast default image.
- Testing DB/browser/extra-services overlays (`--db`, `--browser`, `--with`) are wired purely
  through `moodle-docker-compose`'s own env-var switches - see
  `moodle-docker/bin/moodle-docker-compose` for the full list this maps to.
- **VNC access** for watching behat tests in real-time: use `--with vnc` (default port 5900) or
  `--with vnc:5901` to specify a custom port. With a VNC client (e.g. RealVNC Viewer), connect
  to `127.0.0.1:5900` (password: `secret`) to see the browser executing tests.
- `--bind` (testing only) restores the old whole-tree bind mount directly against
  `versions/<version>/` instead of copy-seeding - an escape hatch, not the default; it pollutes
  the pristine tree, so `-P`/`sync` are disabled with it.
- Plugins live in `~/Progetti`, named `moodle-<plugintype>_<pluginname>`, cloned from
  `tuchsoft/moodle-plugin_template`. Set up PhpStorm's local deploy against `versions/<version>/`.
- **Hostname resolution:** Each instance runs on `moodle-<name>.test`. The `moodle up` command
  automatically adds this hostname to **both** your Gas Mask hosts file and the system `/etc/hosts`.
  - Gas Mask file: `~/Library/Gas Mask/Local/Moodle versions - local.hst`
  - System hosts: `/etc/hosts` (requires sudo/Touch ID prompt on first add)
  - Adding to `/etc/hosts` ensures the hostname resolves even when Gas Mask hasn't reloaded.
