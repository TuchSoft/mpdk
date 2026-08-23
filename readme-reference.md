# Moodle CLI Tool - AI Quick Reference

## What is this tool

Unified CLI for managing Moodle development and testing environments using Docker.

Two backends:
- **phpmoodle** = dev instances (fast, live bind mounts for coding)
- **moodle-docker** = testing instances (full CI environment with real browsers, databases)

## Moosh

Moosh is a Moodle shell. Run commands inside Moodle like a boss.

Get full moosh command list:
```bash
moodle moosh <name> -- --help
```

Or visit: https://moosh-online.com/

## Commands

### Lifecycle

| Command | Description |
|---------|-------------|
| `moodle up <name> -v <ver> -p <port>` | Create or start instance |
| `moodle down <name>` | Stop instance |
| `moodle destroy <name>` | Stop + delete everything |
| `moodle ls` | List all instances |
| `moodle ls --json` | List all instances as JSON |

### Working with instances

| Command | Description |
|---------|-------------|
| `moodle exec <name> [--root] -- <cmd>` | Run command in webserver container (as www-data, or root with --root) |
| `moodle moosh <name> -- <args>` | Run moosh (dev only) |
| `moodle sync <name> [-P local:target]` | Push plugin to testing instance |
| `moodle xdebug <name>` | Enable xdebug (dev only) |

### Code/frontend checks (both dev and testing)

| Command | Description |
|---------|-------------|
| `moodle checklist <name> <plugin> [--] [args]` | Run moodle-checklist quality tool |
| `moodle check <name> <plugin> [--force]` | **Deprecated** — old static checks (use checklist) |
| `moodle test <name> <plugin>...` | Run phpunit + behat (testing only) |
| `moodle js <name> <plugin> [--force]` | Build JS with grunt (amd/yui) |
| `moodle style <name> <plugin>` | Build CSS with grunt |
| `moodle fix <name> <plugin> [--] [args]` | Auto-fix with moodle-checklist |
| `moodle ci <name> -- <args>` | Raw moodle-plugin-ci passthrough |
| `moodle grunt <name> -- <args>` | Generic grunt passthrough |

### Meta

| Command | Description |
|---------|-------------|
| `moodle init` | First-time setup |
| `moodle selfupdate` | Update script |
| `moodle --help` / `moodle <command> -h` | Show help |
| `moodle ref <topic>` | Show LLM reference docs (e.g., readme, moosh) |

## Instance Types

### Dev Instance (default)
```bash
moodle up main -v 502 -p 8080
```

### Dev with live plugin bind
```bash
moodle up feat -v 502 -p 8081 -P ~/Progetti/local_x:local/x
```

### Testing Instance
```bash
moodle up ci -v 502 -t -p 8580
```

## Options Reference

### `up` options

| Flag | Description |
|------|-------------|
| `-v, --version <v>` | Moodle version: 405, 500, 502 |
| `-p, --port <n>` | Host port (required on create) |
| `-P, --plugin <local:target>` | Bind/copy plugin (repeatable) |
| `-t, --testing` | Testing mode (moodle-docker) |
| `--fresh` | Recreate from zero |
| `--db <flavour>` | pgsql (default), mysql, mariadb, mssql, oracle |
| `--with <x,y>` | Testing extras: extras, bbb, matrix, mlbackend, faildump, app:version |
| `--browser <b>` | firefox (default), chrome |
| `--bind` | Testing: bind versions/ directly (escape hatch) |

## Plugin Specs

Format: `~/local/plugin:local/plugin`

Examples:
```bash
-P ~/Progetti/local_x:local/x
-P ~/Progetti/theme_y:theme/y
```

## Versions Available

| Version | PHP | PostgreSQL |
|---------|-----|------------|
| 405 | 8.3 | 13 |
| 500 | 8.4 | 14 |
| 502 | 8.4 | 16 |

## Choosing a name
When creating new instances autonomusly, you will encounter a problem due the dynamic generates hostname, which must be added to the hosts file and require sudo (or gasmask).
To avoid this yuo can select 1 of the already available random names (if the project already has one use that, this apply only to fresh instances).
You can get a available random name by using `moodle availablehost`

## Workflow Examples

### Create dev instance
```bash
moodle up mydev -v 502 -p 8080
```

### Dev with plugins
```bash
moodle up mydev -v 502 -p 8080 -P ~/code/local_mine:local/mine
```

### Create testing instance
```bash
moodle up mytest -v 502 -t -p 8580 --db mariadb --browser chrome --with faildump
```

### Create testing instance with VNC (watch behat tests)
```bash
moodle up mytest -v 502 -t -p 8581 --browser chrome --with faildump,vnc:5900
```

### Run tests
```bash
moodle test mytest local/mine
```

### Sync plugin changes to testing
```bash
moodle sync mytest -P ~/code/local_mine:local/mine
```

### Run moosh commands
```bash
moodle moosh mydev -- course-list
moodle moosh mydev -- user-create username=john
```

### Get moosh help
```bash
moodle moosh mydev -- --help
```

## Paths

| Location | Purpose |
|----------|---------|
| `instances/<name>/` | Instance state |
| `versions/<ver>/` | Moodle source |
| `zip/` | Cached downloads |

## Database Mapping

| Database | dev service | testing service |
|----------|-------------|-----------------|
| pgsql | database-pgsql | db |
| mysql | database-mysql | db |
| mariadb | database-mariadb | db |
| mssql | database-mssql | - |
| oracle | database-oracle | - |
