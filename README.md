# Moodle dev/test environments

Personal toolkit for running multiple Moodle versions locally, both for
plugin/core development and for automated testing (phpunit/behat via
moodle-plugin-ci).

## Layout

- `run` - the `moodle` CLI (symlinked as `/usr/local/bin/moodle`)
- `phpmoodle/` - submodule, owns the unified base images (`tuchsoft/moodle-base:${PHP_VERSION}[-oracle]`) and final Moodle image (`tuchsoft/moodle:${VERSION}-${PHP_VERSION}`) used by both dev and testing instances
- `moodle-docker/` - submodule (`moodlehq/moodle-docker`), used for testing; kept pristine
- `local.yml` - copied into `moodle-docker/local.yml` by `moodle init`; overrides moodle-docker's webserver image to use the unified `tuchsoft/moodle:${VERSION}-${PHP_VERSION}` image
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
- Both **dev** and **testing** instances run on the same unified Docker image (`tuchsoft/moodle:${VERSION}-${PHP_VERSION}`), built on-the-fly by `moodle up` from a base image (`tuchsoft/moodle-base:${PHP_VERSION}`) containing moosh/moosh2, moodle-plugin-ci, Node.js/npm, xdebug, and PHP extensions. Moodle 5.2+ images use **moosh2**; older versions keep legacy moosh.
- The only difference between dev and testing is how plugins are delivered: **dev** uses live bind mounts (`-P`); **testing** uses a copy-seed tree refreshed with `moodle sync <name>`.
- Mode-agnostic commands (`moosh`, `check`, `fix`, `ci`, `js`, `style`, `grunt`) work identically on both dev and testing instances.
- Restricted commands/options: `moodle xdebug` is dev-only; `moodle sync`, `--with`, `--browser`, and `--bind` are testing-only.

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
moodle ls --json                                 # list all instances as JSON
moodle down main                                 # stop (state kept)
moodle destroy feat                              # stop + remove containers/volumes/state

moodle exec main -- bash                         # shell into the webserver container
moodle moosh main -- course-list                 # dev or testing
moodle xdebug main                               # dev only

moodle sync ci -P ~/Progetti/local_x:local/x     # copy a plugin into a testing instance (testing only)
moodle check main local/x                        # static checks (phpcs/phpmd/mustache/...)
moodle test ci local/x local/y                   # phpunit + behat, one or more plugins
moodle js main local/x                           # compile AMD/YUI JS
moodle style main local/x                        # compile CSS
moodle fix main local/x                          # auto-fix code style
moodle ci main -- validate local/x               # raw moodle-plugin-ci passthrough
moodle grunt main -- watch                       # run npx grunt from Moodle root
```

Run `moodle help` for the full command list, or `moodle <command> -h` for a command's options.

## Notes

- **Image architecture:** `phpmoodle/Dockerfile` builds base images (`tuchsoft/moodle-base:${PHP_VERSION}` and `-oracle`) from `moodlehq/moodle-php-apache`, bundling moosh/moosh2, moodle-plugin-ci, the correct Node.js/npm major version per Moodle version, xdebug, and PHP extensions. The base image gates the binaries by PHP version: PHP < 8.3 gets only legacy moosh, PHP 8.3–8.6 gets both, and PHP > 8.6 gets only moosh2. `phpmoodle/dev.Dockerfile` builds the final `tuchsoft/moodle:${VERSION}-${PHP_VERSION}` image on-the-fly during `moodle up` by extracting the Moodle zip and running `npm install`; for Moodle 5.2+ it switches `/usr/local/bin/moosh` to moosh2.
- **Oracle DB support:** `--db oracle` selects the `-oracle` base image tag, which compiles the `oci8` PHP extension - slower to build, and Oracle's client has historically weak arm64 (Apple Silicon) support. Non-oracle flavours stay on the fast default base image.
- Testing DB/browser/extra-services overlays (`--db`, `--browser`, `--with`) are wired purely
  through `moodle-docker-compose`'s own env-var switches - see
  `moodle-docker/bin/moodle-docker-compose` for the full list this maps to.
- **Keep `moodle-docker/` pristine.** Do not edit files inside this submodule. If the
  `moodle-docker-compose` wrapper prints `Including local options from ...` to stdout and that
  interferes with command output, suppress or filter the line in `run`, not in the submodule.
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

## License

Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

Copyright 2025-2026 TuchSoft OÜ.
