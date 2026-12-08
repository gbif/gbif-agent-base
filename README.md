# Local agent sandbox (prototype)

Run Claude Code, OpenAI Codex, or Gemini CLI inside a disposable rootless Podman
container, without mounting the host home directory. Targets Linux and Podman
Machine on macOS.

See the [changelog](CHANGELOG.md) for launcher and image changes.

## Overview

```text
                     host (Linux / macOS)
  +-------------------------------------------------------+
  | agent launcher                                        |
  |  - choose agent + image                               |
  |  - check repository visibility and credential names  |
  |  - pass selected project bind mounts                  |
  |                                                       |
  |  project A ---- RW ----> /workspace/project-a          |
  |     .git/ (read-only by default)                       |
  |  project B ---- RW ----> /workspace/project-b          |
  |                                                       |
  |  Podman volume agent-home-claude ------------------+   |
  |  Podman volume agent-maven-cache ------------------+   |
  +---------------------------------------------------|---+
                                                      |
                     disposable container            |
  +---------------------------------------------------|---+
  | agent-base or agent-dev (Claude / Codex / Gemini) |   |
  |       agent-dev also has development tools        |   |
  |                                                   v   |
  |                 /home/agent (persistent per agent)     |
  |                 /home/agent/.m2/repository (shared)    |
  |             /workspace/<project-name>/ (mounts)       |
  +-------------------------------------------------------+
```

## Build and install

The launcher requires Podman and [Bash](https://www.gnu.org/software/bash/) 4.4
or newer. On macOS, start a Podman machine. The visibility check uses host
Git and curl. An authenticated [GitHub CLI](https://cli.github.com/) provides
a fallback. [Task](https://taskfile.dev/) provides optional image build commands.

```sh
task build                # builds the shared foundation, base, and dev
task full-rebuild         # rebuilds all three without cached layers
task cleanup              # prompts before pruning dangling Podman images
task install              # installs launcher at ~/.local/bin/agent
```

Without Task:

```sh
refresh="$(date -u +%s)-$$"
podman build --pull=always -f Containerfile.foundation -t localhost/agent-foundation:latest .
podman build --pull=never --build-arg AGENT_REFRESH="$refresh" -f Containerfile.base -t localhost/agent-base:latest .
podman build --build-arg AGENT_REFRESH="$refresh" -f Containerfile.dev -t localhost/agent-dev:latest .
bash ./install.sh
```

The installer only copies the `agent` launcher. Override its destination with
`INSTALL_DIR="$HOME/bin" bash ./install.sh`. Make sure it is on `PATH`.
`task build` checks for a newer Node base and refreshes Debian's CA bundle
and the three agent CLIs on every run. Putting the refresh at the end lets
Podman reuse the dev toolchains and Chromium when their inputs stay the same.
A newer Node base can invalidate those layers. If a connection uses a private
CA, the agent container must trust that CA.

`task cleanup` prunes dangling images across the current Podman connection,
including images from other projects. It keeps tagged images, containers and
named volumes, including agent homes and the Maven cache.

## Shared development image

`agent-base` contains the agent CLIs and common shell tools. `agent-dev` adds:

- Ruby and Bundler; Node/npm with nvm, pnpm and Yarn.
- Python 3.13 with uv for additional Python versions and environments, plus system Python.
- Java 17 (default) and Java 25 JDKs with Maven, Go, and Rust through rustup with Cargo, rustfmt and Clippy.
- GCC/G++, make, CMake, pkg-config and common native extension headers.
- SQLite and PostgreSQL clients, without database servers.
- eza, yq, go-task (`task`), ShellCheck, shfmt, yamllint and Git LFS.
- Archive, file inspection, process and network diagnostic utilities, UTF-8 locales and timezone data.
- Playwright with Chromium and its system dependencies for browser checks.
- Helm and kubeconform for local chart rendering and manifest validation.

GitHub CLI (`gh`) and kubectl are intentionally excluded. No cluster credentials,
container socket or host kubeconfig are mounted automatically. Kubernetes schemas
are not bundled: kubeconform downloads schemas when validating, and custom resource
schemas must be supplied separately. For example:

```sh
helm lint ./chart
helm template example ./chart | kubeconform -strict -summary
```

The launcher defaults to `dev`; `--image backend` remains an alias for `dev`.
`task backend` also builds the legacy image tag for direct Podman callers.
Run `task smoke` after building to check tools and a headless browser as an
unprivileged user with a fresh temporary home.

Baked toolchains live outside `/home/agent`, so existing home volumes do not hide
new image installations. nvm is loaded for interactive and noninteractive Bash;
other compatible shells can source `/opt/nvm/nvm.sh` after setting
`NVM_DIR=$HOME/.nvm`. User-installed Node/Python/Rust versions and Ruby gems
persist in the home volume. Rust's initial `image` toolchain links to the bundled
toolchain; install a named version with rustup when a project needs one.
Ruby uses Debian's version; multiple Ruby versions need a separate version manager.
Use project Maven/Gradle wrappers and project-pinned dependencies where available.

Plain `java` and `javac` use Java 17. `java25` and `javac25` run the bundled
Eclipse Temurin 25 JDK directly. Agents can select Java 25 for a single build:

```sh
JAVA_HOME="$JAVA25_HOME" PATH="$JAVA25_HOME/bin:$PATH" mvn verify
# Or use the same environment with ./mvnw or ./gradlew.
```

To select it for the rest of a shell session:

```sh
export JAVA_HOME="$JAVA25_HOME"
export PATH="$JAVA_HOME/bin:$PATH"
java -version
```

`JAVA25_HOME` points to `/opt/java25`, outside the persistent home volume.
Runtime selection applies to that process and its children; new containers
start with Java 17 again. Rebuild `agent-dev` and start a new session to get
the additional JDK.

Builds intentionally follow upstream versions for Go, Rust, uv, helper binaries,
Node package managers and browser tooling. Python, nvm and Helm defaults can be
overridden with `--build-arg PYTHON_VERSION=...`, `NVM_VERSION=...`, and
`HELM_VERSION=...`. Rebuild to update baked tools; existing user-selected runtime
versions remain selected. Pin upstream images and tool versions before requiring
reproducible releases. Browsers and native build tools make `dev` substantially
larger than `base`.

## Usage

From a repository root:

```sh
agent claude
agent codex
agent gemini --image base
agent claude --git rw      # permit staging, commits and branches
agent bash --image dev
agent claude --memory 10g
agent codex --memory 3g
```

`--memory` sets the limit for one session and defaults to 6 GiB. On macOS,
check the VM's memory allocation with `podman machine list`. The VM needs
enough RAM for the session and any other workloads running inside it.

`agent codex` automatically passes
`--dangerously-bypass-approvals-and-sandbox`. Podman provides the isolation;
Codex can run commands, including Maven builds, without individual approvals or
an additional command sandbox. This also applies to `agent codex -- resume --last`.
The base and dev images disable automatic app-server startup by default, so a
normal launch in a fresh container uses Codex's embedded app server. Codex
user and project settings can override the default.
Reinstall the launcher with `bash ./install.sh` after updating it, then start a
new container session; no image rebuild is needed for this change. Existing
sessions keep their original permission settings.

For Claude Code, use `agent claude -- --continue` to reopen the most recent
session in the current project. Use `agent claude -- --resume` for the picker
or `agent claude -- --resume SESSION_ID` to open a specific session.

At a checkout root, `--git ro` is the default and allows the
agent to read history and run commands such as `git diff`. Use `--git rw` to
permit staging, commits, and other Git metadata writes.

Every project is mounted at `/workspace/<project-directory-name>`; the first
project is the container's working directory. With no `--project`, the launcher
uses the current directory. This keeps repository directories together and leaves
`/workspace` itself unmounted. For example, a project named `backend` starts at
`/workspace/backend`.

Mount multiple projects:

```sh
agent claude --project "$HOME/code/backend" --project "$HOME/code/shared-library"
agent codex --project . --project ../common -- --help
```

Directory names must be distinct across projects. If two selected paths have
identical final directory names, the launcher exits with an error rather than
silently mounting one over the other. No project files are copied into the
container; the bind mounts still write directly to their host directories.

## Open a development service in your browser

```sh
agent codex --port 8080
agent claude --port 7900:8080 --port 5173
agent codex --port 8070 -- resume --last
```

In the first example, run the service on `0.0.0.0:8080` inside the container
and open `http://127.0.0.1:8080` on your machine. In the second example,
open `http://127.0.0.1:7900` for the same container port. The mapping is
`HOST:CONTAINER`, uses TCP, and listens on host IPv4 loopback only. Repeat
`--port` for each service. You can restart the service inside the same agent
session and reuse the address. The host port is released when the container exits.

Connections from the container to host services depend on the Podman network
backend and, on macOS, the Podman VM. Services can be reachable through
`host.containers.internal` or the host's network addresses. Enforce any
container-to-host restrictions through the host or VM network policy.

## Recover from a Codex workspace routing timeout

If Codex exits with `account/read failed: workspace routing discovery timed out
(code -32603)`, try starting it with an embedded app server:

```sh
agent codex -- --no-daemon
agent codex -- --no-daemon resume --last
```

Codex uses `resume --last` to continue the most recent session, `resume SESSION_ID`
to open a specific session, and `resume` to show the picker. Run
`agent codex --help` for examples that combine launcher and Codex options.

These commands use your existing sign-in, configuration, and sessions.
The explicit flag is useful for older images or when a configuration
override enables the daemon. Run `task build` to pick up the image default.
See the [Codex CLI reference for `--no-daemon`](https://learn.chatgpt.com/docs/cli/reference)
and the [upstream report for this error](https://github.com/openai/codex/issues/52928).

If the timeout persists with `--no-daemon`, check the network and try a fresh
home on the same image and project:

```sh
agent codex -- --version
agent codex -- doctor --network-only --summary
agent codex --fresh-home -- --no-daemon
```

Add the same `--image` and `--project` options you normally use. The temporary
home starts without your saved sign-in or sessions and is removed on exit.
Sign in there if you need to test a prompt. Your regular home is available on
the next launch without `--fresh-home`. Project mounts and the shared Maven
cache still apply. Older CLI images may lack `--no-daemon` or `doctor`.

## Maven cache and VPN connectivity

When using `--image dev` (the default), the launcher mounts a named
`agent-maven-cache` volume at `/home/agent/.m2/repository`. This is **shared
between all agent CLIs and projects**, survives container removal, and is
separate from the host's `~/.m2` directory. It is **not** mounted under
`/workspace`; the project folder should not gain a `.m2` cache from this mount.
The `base` image does not mount it. If a project still produces a `.m2` folder,
check project-specific Maven configuration or the invoked build command.

The cache does **not** include Maven `settings.xml`. Private Maven repositories
may still require separate mirror configuration and credentials; do not mount
your host settings file without reviewing it. A shared writable dependency
cache is not a trust boundary: any agent can modify cached artifacts.

Test whether the default network path reaches a service available on the VPN:

```sh
bash ./vpn-test.sh
# or
 task vpn-test
# optional alternative endpoint
bash ./vpn-test.sh 'http://mq.gbif.org:15672/'
```

The diagnostic compares host and container HTTP connectivity (including DNS)
using `curl`. Any HTTP status, including 401 or 403, confirms that a server
responded; the script does not send credentials. It needs the base image built
first (`task base`). On macOS, Podman networking passes through its Linux VM;
some university VPNs may prevent private DNS or routes from working there.


With no `--project` flags, the current directory is the primary project.
`--` separates launcher flags from the agent's own flags.

Before starting Podman, the launcher checks whether every configured fetch
and push remote points to a public `github.com` repository. It tries GitHub's
anonymous HTTPS Git endpoint first and can fall back to the host GitHub CLI
(`gh`). Private, internal, local-only, and other unverified checkouts get a
mount note. For a full checkout, the launcher suggests a narrower mount.

```sh
agent codex --project "$HOME/code/private-repo/service"
```

The launcher shows the resolved paths and warnings. A verified public checkout
with read-only Git metadata and a clean preflight starts immediately. For
warnings or possible credential matches, type `confirm` in the terminal.
The legacy `--yes` flag cannot approve a warning. A subdirectory mount leaves
the parent checkout and its `.git` outside the mount unless separately shared.
Builds that depend on sibling directories may need additional project paths.

Git objects, reflogs and local configuration can expose passwords or tokens,
including those removed from the current checkout. The launcher warns when
sharing writable root `.git`, a Git metadata file or link, direct object
storage, or nested Git metadata. The `--git` mode applies to a regular root
`.git` directory. Nested metadata can be writable through the project mount.

The credential check looks for names such as `.env`, `.git-credentials`,
`password.txt`, Maven settings, service-account JSON, keystores, and hidden
credential directories. It also checks the first 256 KiB of common text
configuration and source files for private-key headers, common token formats,
and password or secret assignments. The launcher lists paths to review for
possible credentials and explains why each path matched. The scan goes five
levels deep, skips Git history and common fixture, example, and generated
dependency directories, and reports up to eight matches per project.

## Lifetime, persistence and concurrent projects

- `podman run --rm -it`: a fresh container is created for each invocation and
  deleted on exit. There is no automatic restart or resumption of the process.
- Home/config volumes are **persistent per agent CLI**, named `agent-home-claude`,
  `agent-home-codex`, `agent-home-gemini` (and `agent-home-bash` for shells).
  Credentials, settings and session files stored under `/home/agent` survive.
- Volumes are **shared across all projects for that agent**, not per project.
  This is intentional for convenient sign-in, but means agent-side history and
  config can be accessed by subsequent sessions using the same agent.
- The Maven repository volume is shared among development agent sessions, including
  concurrent sessions; cache writes can conflict and downloaded artifacts should
  not be treated as trusted merely because they are cached.
- Concurrent agent sessions may share the same home volume and project files.
  Do not run simultaneous writers on the same worktree without coordination.
- All source edits are immediately reflected on the host via bind mounts.
  Removing a container does **not** undo source modifications.
- See persisted volumes with `podman volume ls`. Removing a home volume loses
  the agent's stored authentication and settings.

## Security model and limitations

- Project directories are writable. At checkout roots, the launcher's read-only
  `.git` mount protects against ordinary metadata writes.
- No host `$HOME`, host SSH agent, browser profile or Podman/Docker socket is
  deliberately exposed; the agent has its own persistent configuration volume.
- Automatic Podman proxy variable forwarding is disabled because proxy URLs can
  contain credentials. Environments that require a proxy need container-side
  proxy configuration.
- Rootless Podman is the intended setup; dropped Linux capabilities, no-new-privileges,
  and resource limits are enabled. On macOS Podman operates inside a Linux VM.
- **Network access is unrestricted**; agents can transmit any files visible
  through mounts, including `.env` files and secrets inside repositories.
- Mounted project paths can contain credentials, symlinks or nested repositories.
  Inspect them before granting access. Mounting multiple repositories increases
  how much data the agent can read or alter.
- `HOME` is persistent, and each agent can inspect its own credentials and
  history, including data retained from earlier projects. A scoped project
  mount limits local checkout access. An agent with repository credentials
  in its home volume can still use those credentials over the network.
- Login flows may require copying a browser URL or device code from the CLI.
- The Node.js base and npm-installed agent CLIs use floating versions. Pin
  versions and establish a patch/update policy before team rollout.
- Not yet covered: automated network allowlists,
  project-secret exclusion, read-only container rootfs, SELinux labeling,
  Maven settings/credentials and automated Podman integration tests.

## Back up and restore agent volumes

Close agent sessions and stop other containers writing to agent volumes before
backing up. Run `task backup` to export the existing agent home volumes and
shared Maven cache. The task prints the path to a new, private backup directory
in your home folder. Set `BACKUP_DIR` to choose a different new directory.
The archives can contain credentials and session history.

```sh
task backup
task restore BACKUP_DIR="$HOME/podman-volume-backup-YYYYMMDD-HHMMSS" PODMAN_CONNECTION=agent-200
```

Both tasks accept `PODMAN_CONNECTION` to select a named connection. Restore
checks every archived volume name on that connection and aborts before
creating anything if any target already exists, even if it is empty. Run
restore before starting agents on the new machine.
