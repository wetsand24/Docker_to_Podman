# Docker to Podman: move a home lab and keep the data

Every compose file, Quadlet file and command from my video, in the order I ran them. I move a normal home lab (Uptime Kuma, ntfy, Vaultwarden, Paperless-ngx with its database, Homepage, Caddy and Watchtower) from Docker to rootless Podman with the same compose files and all the data, then make every app start on boot, update overnight and show up on a web page, and finally remove Docker.

Video: https://youtu.be/fCWpRmPdS-0

Tested on 2026-12-10 and 2026-12-11 on Ubuntu Server 26.04.1 LTS with Podman 5.7.0 (Ubuntu's package), coming from Docker Engine 29.10.2 and Docker Compose v5.8.1 out of Docker's own apt repository. Cockpit 360 and cockpit-podman 124 for the web page.

The lab values you will want to change to your own:

| In my files | What it is | Change it to |
|---|---|---|
| `demo` | my Linux user (user ID 1000) | your user name |
| `10.37.0.65` | my lab server's address | your server's address |
| `America/New_York` | the time zone in the apps | your time zone |
| `/opt/stacks/<app>` | one folder per app, each with its compose file | wherever your compose folders are |
| `/opt/certs` | a certificate from my own lab CA, for the https apps | your own certificate, or drop the https lines ([how I made mine](#lab-note-https-with-a-home-ca)) |

## What's in this repo

| Path | What it is |
|---|---|
| `compose/` | The compose files as they were on Docker, one folder per app, exactly as the video starts with them |
| `move-volumes.sh` | The script from Step 2 that copies Docker's named volumes into Podman |
| `quadlets/` | Every Quadlet file from Step 3: 8 `.container` files, 2 `.network` files and 1 `.volume` file |

Before you start, back up your compose folders and Docker's volume folder (`/var/lib/docker/volumes`). Step 2 copies the volumes instead of moving them, so Docker's copy stays until Step 5, but a backup costs nothing.

## Step 1: Install Podman

On Ubuntu 26.04 it's one command, and it gives you Podman 5.7.0 (29 packages, an 87.8 MB download):

```bash
sudo apt install podman
podman --version
```

### On Ubuntu 24.04 or 22.04

Ubuntu 24.04 ships Podman 4.9 and 22.04 ships 3.4. On 24.04, `podman compose` (Steps 1 and 2) works, but the `podman quadlet` commands I use in Step 3 only came in Podman 5.6. On 22.04, Podman 3.4 has no `podman compose` at all.

What I would do is back up first (your compose folders and Docker's volumes), then upgrade Ubuntu with its own release upgrade:

```bash
sudo do-release-upgrade
```

That takes 24.04 to 26.04. From 22.04 it takes two runs (22.04 to 24.04, then 24.04 to 26.04), or you install 26.04 fresh. Check what you have afterwards with `podman --version`.

### Switch on Podman's socket

`podman compose` borrows Docker Compose, the separate program that came with Docker, and Docker Compose talks to its engine through a socket. This switches on Podman's socket for your user:

```bash
systemctl --user enable --now podman.socket
```

For my user it lives at `/run/user/1000/podman/podman.sock` (1000 is my user ID, `id -u` prints yours).

## Step 2: Move the data and start the same compose files

### Stop Docker first

Docker still holds the ports, so it has to stop before Podman can start anything. `docker compose down` removes the containers and keeps the volumes, as long as you don't add `-v` (that deletes the volumes too).

```bash
cd /opt/stacks/ntfy
sudo docker compose down
```

Then the other five folders in one loop:

```bash
for a in uptime-kuma vaultwarden paperless homepage \
watchtower; do (cd /opt/stacks/$a && sudo docker compose down); done
```

Then stop Docker and keep it off after a reboot. The warning about `docker.socket` is fine, because the socket is in the same command and stops with it.

```bash
sudo systemctl disable --now \
docker.service docker.socket
systemctl is-active docker
```

`is-active` should say `inactive`.

### Where your data lives

A compose file keeps data in one of two ways:

- A bind mount, like `./data:/app/data` in Uptime Kuma's file: a folder you picked yourself next to the compose file. Podman reads that same folder, so it stays where it is.
- A named volume, like `data:/data` in Vaultwarden's file: a folder Docker made for you under `/var/lib/docker/volumes`, with the app's folder name in front, so on disk it's `vaultwarden_data`.

Rootless Podman keeps its volumes in your home folder, under `~/.local/share/containers/storage/volumes`, and it never looks in Docker's folder, so every named volume has to be copied over.

### Copy one volume by hand

This is ntfy's volume, called `cache` in its compose file and `ntfy_cache` on disk:

```bash
cd ~
mkdir ~/volume-move
sudo tar -C /var/lib/docker/volumes/ntfy_cache/_data \
-cf ~/volume-move/ntfy_cache.tar .
podman volume create ntfy_cache
podman volume import ntfy_cache ~/volume-move/ntfy_cache.tar
```

The new volume has the exact same name, so ntfy's compose file doesn't change at all. To check the copy:

```bash
podman volume inspect ntfy_cache --format '{{.Mountpoint}}'
ls ~/.local/share/containers/storage/volumes/ntfy_cache/_data
```

You should see `cache.db`, the file with ntfy's messages.

### The rest with move-volumes.sh

[`move-volumes.sh`](move-volumes.sh) does the same tar, create and import for every named volume in Docker's folder, and skips the ones that aren't named volumes or are already in Podman. Put it in your home folder (`nano move-volumes.sh`, paste, save) and run it as your normal user. It asks for your sudo password, because Docker's folders belong to root.

```bash
bash move-volumes.sh
podman volume ls
```

Mine printed one line per volume: it imported `homepage_caddy_data`, `paperless_pgdata`, `paperless_redisdata` and `vaultwarden_data`, and skipped `ntfy_cache`, which I had already moved. `podman volume ls` then listed all five with the same names Docker gave them.

Keep `~/volume-move` with the tar copies as a backup until you're happy.

### If you ran podman compose up before stopping Docker

That's what most people try first, and it's what I did in my first run. The start fails with `address already in use`, because Docker still holds the port, but Podman has already made a new, empty volume with the app's volume name. `podman volume create ntfy_cache` then fails because the name is taken. Clean it up first, in the app's folder:

```bash
podman compose down
podman volume rm ntfy_cache
```

### Start the same compose files

In every folder except Watchtower's (Podman's own updater replaces it in Step 4):

```bash
cd /opt/stacks/paperless && podman compose up -d
cd /opt/stacks/uptime-kuma && podman compose up -d
cd /opt/stacks/homepage && podman compose up -d
cd /opt/stacks/ntfy && podman compose up -d
cd /opt/stacks/vaultwarden && podman compose up -d
```

Apps with a copied volume warn `volume "ntfy_cache" already exists but was not created by Docker Compose`. That's fine, compose uses the copy as it is.

I got three errors:

| App | Error | Cause |
|---|---|---|
| Paperless | `open /opt/stacks/paperless/docker-compose.env: permission denied` | compose now runs as my user, and the file belonged to root |
| Uptime Kuma | exits, and `podman logs uptime-kuma 2>&1 \| tail -4` shows `SQLITE_READONLY: attempt to write a readonly database` | same cause |
| Caddy (Homepage folder) | `rootlessport cannot expose privileged port 80 ... (currently 1024)` | only root may open ports below 1024 |

### Fix 1: give the stacks folder to your user

Rootless Podman maps your user to root inside the container. Folders made by the real root belong to nobody inside the container, so the apps can't write to them.

```bash
sudo chown -R demo:demo /opt/stacks
ls -l /opt/stacks
```

`demo:demo` is my user name twice (user and group), so put yours there.

### Fix 2: let normal users open port 80

```bash
echo "net.ipv4.ip_unprivileged_port_start=80" | sudo tee /etc/sysctl.d/99-rootless-ports.conf
sudo sysctl --system
```

The setting sits in its own file, so it survives a reboot, and `sysctl --system` loads it right away. It lets any program on the server open ports 80 to 1023. On a home server that runs only my own apps I'm fine with that. If you're not, see [Not lowering the port limit](#not-lowering-the-port-limit).

Then start the three that failed again, one folder at a time:

```bash
cd /opt/stacks/paperless && podman compose up -d
cd /opt/stacks/uptime-kuma && podman compose up -d
cd /opt/stacks/homepage && podman compose up -d
podman ps -a --format "table {{.Names}}\t{{.Status}}"
```

All 8 containers were Up, and every app still had its data: Vaultwarden's logins, Paperless's 30 documents and ntfy's messages.

### Uptime Kuma's ping monitors

Two more changes, both in Uptime Kuma's compose file.

A rootless container on its own network can't reach the server it runs on, so every monitor that checks an app on the same server times out (`timeout of 48000ms exceeded`). I deleted the two `ports` lines and put `network_mode: host` in their place, which puts Uptime Kuma on the server's own network, where it answers on port 3001 directly.

After that, the ping monitors still failed with `spawn EPERM` (not permitted), because Podman removes the permission to send pings that Docker gives by default. `NET_RAW` gives that one permission back. Host network alone does not fix it, I tested that.

The file after both changes:

```yaml
services:
  uptime-kuma:
    image: louislam/uptime-kuma:2
    container_name: uptime-kuma
    restart: unless-stopped
    environment:
      TZ: America/New_York
    network_mode: host
    cap_add:
      - NET_RAW
    volumes:
      - ./data:/app/data
```

```bash
cd /opt/stacks/uptime-kuma && podman compose up -d
```

Every monitor turned green. In Quadlet the same two lines are `Network=host` and `AddCapability=NET_RAW`, and [`quadlets/uptime-kuma.container`](quadlets/uptime-kuma.container) already has both.

### Homepage's status badges (and any app that mounts docker.sock)

Homepage asks Docker for each container's status through Docker's socket, `/var/run/docker.sock`, mounted inside the container. On Podman that socket isn't there any more, so the badges show errors (`EACCES ... /var/run/docker.sock` in its log). The fix is to mount Podman's socket from Step 1 in the same spot.

While you're still on compose, change the line in Homepage's compose file to:

```yaml
      - /run/user/1000/podman/podman.sock:/var/run/docker.sock:ro
```

Once Homepage runs from Quadlet (Step 3), the compose file isn't read any more, and the line goes in `homepage.container` instead:

```ini
Volume=%t/podman/podman.sock:/var/run/docker.sock:ro
```

`%t` is filled in by Quadlet with your user's folder under `/run/user` (`/run/user/1000` for me). [`quadlets/homepage.container`](quadlets/homepage.container) already has it. If you add it to your own file, reload and restart:

```bash
systemctl --user daemon-reload
systemctl --user restart homepage
```

Other apps that mount docker.sock, like Dozzle, take the same line. I only tested it with Homepage and Watchtower.

## Step 3: Start on boot

### Linger

Rootless containers belong to your login. When I closed my SSH window, every container had stopped a minute later. Linger keeps your user's services running while you're logged out and starts them at boot:

```bash
sudo loginctl enable-linger demo
loginctl show-user demo -p Linger
```

The check should say `Linger=yes`.

### Why Quadlet and not restart: unless-stopped

With linger on, I rebooted and nothing came back: every compose container stayed Exited. On Docker the daemon reads `restart: unless-stopped` at boot, and Podman has no daemon to read it. Podman's own `podman-restart.service` on Ubuntu's 5.7.0 only starts containers set to `restart: always`, and it can't update them or roll them back, which Step 4 needs. (`podman ps -a` may also show `Exited (0) 292 years ago` on one line. That's a clock quirk in Podman and nothing to worry about.)

A Quadlet is a small text file, one per container, that Podman turns into a systemd service for you. systemd is the part of Linux that starts services at boot and restarts them if they crash. For your user, Podman looks for these files in `~/.config/containers/systemd`, and the file name becomes the service name, so `ntfy.container` becomes `ntfy`.

### Clear out the compose containers

So only Quadlet runs these apps from now on:

```bash
for a in ntfy uptime-kuma vaultwarden paperless homepage \
watchtower; do (cd /opt/stacks/$a && podman compose down); done
```

`down` without `-v` leaves the volumes alone, so `podman volume ls` still lists all five.

### Write ntfy's Quadlet file by hand

```bash
mkdir -p ~/.config/containers/systemd
nano ~/.config/containers/systemd/ntfy.container
```

This is what I typed, line by line from ntfy's compose file ([`quadlets/ntfy.container`](quadlets/ntfy.container)):

```ini
[Unit]
Description=ntfy notifications

[Container]
Image=docker.io/binwiederhier/ntfy:latest
ContainerName=ntfy
Exec=serve
PublishPort=8080:80
PublishPort=8443:443
Environment=TZ=America/New_York
Environment=NTFY_BASE_URL=https://10.37.0.65:8443
Environment=NTFY_LISTEN_HTTPS=:443
Environment=NTFY_CERT_FILE=/ssl/homelab.crt
Environment=NTFY_KEY_FILE=/ssl/homelab.key
Environment=NTFY_CACHE_FILE=/var/cache/ntfy/cache.db
Environment=NTFY_CACHE_DURATION=8760h
Volume=ntfy_cache:/var/cache/ntfy
Volume=/opt/certs:/ssl:ro
HealthCmd=wget -q --tries=1 http://localhost:80/v1/health -O - || exit 1
HealthInterval=60s
Notify=healthy
AutoUpdate=registry

[Service]
Restart=always

[Install]
WantedBy=default.target
```

Where each line comes from:

- `image:` becomes `Image=` with the full name, `docker.io/` in front and `:latest` at the end, because the updates in Step 4 need the full name.
- `container_name:` becomes `ContainerName=`, and `command: serve` becomes `Exec=serve`.
- Each port becomes its own `PublishPort=` line, server port on the left, the same as in compose.
- Each environment line becomes an `Environment=` line, one variable per line.
- The volume uses the full name it has on disk, `ntfy_cache`. If you write just `cache`, Podman makes a new, empty volume called `cache` and ntfy starts without its messages.
- The health check's test becomes `HealthCmd=`. I kept just the wget part, which already fails when ntfy doesn't answer. `Notify=healthy` tells systemd that ntfy only counts as started once that check passes (Step 4's rollback needs it).
- `AutoUpdate=registry` lets Podman's updater check for a newer image.
- `restart: unless-stopped` becomes `[Service]` `Restart=always`, so systemd starts ntfy again if it crashes.
- `[Install]` `WantedBy=default.target` starts it when your user's services start at boot. Without it, ntfy never starts on boot.

Save with Ctrl+O and Enter, close with Ctrl+X, then:

```bash
systemctl --user daemon-reload
systemctl --user start ntfy
systemctl --user is-active ntfy
```

`daemon-reload` is the moment Podman turns the file into a service. `is-active` should say `active`.

Two messages you may see:

- If you leave `docker.io/` off the image, the start fails (`Job for ntfy.service failed`), and `journalctl --user -u ntfy --no-pager | grep -m1 Error` says `short name: auto updates require fully-qualified image reference`. That comes from the `AutoUpdate` line.
- `systemctl --user enable ntfy` says the unit is `transient or generated`. That's expected, the `[Install]` section already does that job.

### Your own apps: compose to Quadlet

Copy ntfy's file, name the copy after your app, and change it line by line from your compose file. The table has the lines I needed plus the common ones I didn't. I checked the keys against the [Podman 5.7 podman-systemd.unit page](https://docs.podman.io/en/v5.7.0/markdown/podman-systemd.unit.5.html). Lines go under `[Container]` unless the table says otherwise.

| compose | Quadlet | Note |
|---|---|---|
| `image: lscr.io/x/y:latest` | `Image=lscr.io/x/y:latest` | The full name with the registry. No registry in compose means `docker.io/`, no tag means add `:latest` (needed for `AutoUpdate=registry`). Don't put `docker.io/` in front of `ghcr.io` or `lscr.io` names. |
| `container_name: x` | `ContainerName=x` | |
| `command: serve` | `Exec=serve` | Arguments after the image. |
| `ports: - "8080:80"` | `PublishPort=8080:80` | One line per port. |
| `volumes: - data:/data` (named) | `Volume=myapp_data:/data` | The full name on disk: folder name, `_`, volume name. |
| `volumes: - ./data:/data` (bind) | `Volume=/opt/stacks/myapp/data:/data` | Full path. A relative path is read from the Quadlet file's folder, not the compose folder. |
| `environment: TZ: ...` | `Environment=TZ=America/New_York` | One line per variable. |
| `env_file: .env` | `EnvironmentFile=/opt/stacks/myapp/.env` | Full path. |
| `devices: - /dev/dri:/dev/dri` | `AddDevice=/dev/dri` | A graphics card for Jellyfin, Plex or Immich. Rootless, your user has to be in the `render` (and `video`) group on the server. `AddDevice=-/dev/dri` skips it if it's missing. |
| `network_mode: host` | `Network=host` | |
| `networks: [proxy]` (shared, external) | `Network=proxy.network` plus a `proxy.network` file | See [A shared network for your reverse proxy](#a-shared-network-for-your-reverse-proxy). |
| `cap_add: [NET_RAW]` | `AddCapability=NET_RAW` | Space-separated for several. |
| `depends_on: [db]` | `[Unit]` `Requires=myapp-db.service` and `After=myapp-db.service` | `x.container` becomes `x.service`. |
| `restart: unless-stopped` | `[Service]` `Restart=always` | Plus `[Install]` `WantedBy=default.target` to start on boot. |
| `healthcheck: test: [...]` | `HealthCmd=...`, `HealthInterval=60s` | Needed for the rollback in Step 4. The command has to exist in the image (curl or wget). |
| `user: "1000:1000"` | `User=1000` and `Group=1000` | `Group=` without `User=` is an error. |
| `- /var/run/docker.sock:/var/run/docker.sock:ro` | `Volume=%t/podman/podman.sock:/var/run/docker.sock:ro` | Homepage, Dozzle and others. Needs the socket from Step 1. |
| a named volume another file refers to by file | an `x.volume` file with `[Volume]` `VolumeName=old_name` | Only when a `.container` says `Volume=x.volume:...` (Paperless's database). `Volume=old_name:/path` works without one (ntfy). |
| anything without its own key | `PodmanArgs=--flag value` | Last resort. The docs advise against it because Quadlet can't check it. |

Then do four checks on every file:

1. The volume name is the one `podman volume ls` shows.
2. The image has its full name.
3. There is an `[Install]` section.
4. After `systemctl --user daemon-reload`, `systemctl --user status myapp` has no errors.

#### Images with PUID and PGID (linuxserver.io)

Rootless Podman maps root inside the container to your user, while PUID=1000 inside maps to a different user number on the server, so files in your bind mounts end up owned by a number you don't have. There are two ways around it, and I have not tested either in this lab, so try one app first:

- `Environment=PUID=0` and `Environment=PGID=0`. The app runs as root inside the container, which is your user on the server, so the files are yours.
- Keep PUID=1000 and PGID=1000 and add `UserNS=keep-id:uid=1000,gid=1000`, which maps your user to 1000 inside. Check that the app still starts, because images built on s6 need root to start.

#### Databases in a bind mount

If your compose file has `./db:/var/lib/postgresql/data` (or `./db:/var/lib/mysql` for MariaDB), then after the `chown` in Step 2 the database files belong to root inside the container, while Postgres and MariaDB run as user 999 and can't write. Give the folder to 999 inside the container:

```bash
podman unshare chown -R 999:999 /opt/stacks/myapp/db
```

999 is the postgres and mysql user in the official images. Check yours with `podman run --rm --entrypoint id <image> postgres` (or `mysql`). My Paperless database uses a named volume, and `tar` kept its owner (999 inside the container), so it needed nothing.

#### A shared network for your reverse proxy

If your proxy (Caddy, Nginx Proxy Manager) reaches apps by name, like `reverse_proxy vaultwarden:80`, on an external Docker network, make `~/.config/containers/systemd/proxy.network`:

```ini
[Network]
NetworkName=proxy
```

and put `Network=proxy.network` in the proxy's and every app's `.container` file. Name lookup is on by default on Podman networks, and that is what my Paperless network relies on (the webserver finds `db` and `broker` by name). I didn't test a shared proxy network across separate apps in this lab.

#### podlet

[podlet](https://github.com/containers/podlet) (v0.3.2, a separate download, not in Ubuntu's repositories) writes a first draft from a compose file. I tried it on my six compose files. It got the ports, environment lines and health checks right, but Paperless's file needed edits by hand before it would convert, and it kept the short volume names (`Volume=cache:/var/cache/ntfy`), so ntfy and Vaultwarden started on new, empty volumes. It also made no network, so Paperless and Caddy couldn't reach the containers they talk to. If you use it, do the four checks above on every file, add `[Install]` (`-i`), the full image names and `AutoUpdate`, and a `.network` file for apps with more than one container.

### The other apps

The rest of my files are in [`quadlets/`](quadlets). On my server they sat in a folder called `quadlets` in my home folder. This repo wasn't public yet when I recorded, so I put them there myself; you can get them with:

```bash
git clone https://github.com/wetsand24/Docker_to_Podman.git
cp -r Docker_to_Podman/quadlets ~/quadlets
```

Change the lab values in them first (see the table at the top), then one `cp` copies them all into Podman's folder:

```bash
cp ~/quadlets/* ~/.config/containers/systemd/
cd ~/.config/containers/systemd
cat paperless.network
cat paperless-pgdata.volume
```

Paperless needs two more kinds of file. `paperless.network` makes the private network its three containers use to find each other by name (`homepage.network` does the same for Homepage and Caddy). `paperless-pgdata.volume` points at the database volume moved in Step 2, by its old name, `paperless_pgdata`. You only need a `.volume` file when a container file names the volume by file, like Paperless's database.

Homepage's `services.yaml` named the Paperless container `paperless-webserver-1` under compose. The Quadlet container is called `paperless-webserver`, so change that line or the Paperless badge goes missing:

```bash
sed -i 's/container: paperless-webserver-1/container: paperless-webserver/' /opt/stacks/homepage/config/services.yaml
```

Then load and start everything:

```bash
systemctl --user daemon-reload
systemctl --user start vaultwarden \
uptime-kuma paperless-webserver homepage caddy
podman quadlet list \
--format "table {{.Name}}\t{{.Status}}"
```

`podman quadlet list` showed 11 items: the 8 containers `active/running`, and the network and volume files `active/exited`, because those only run once. Starting the Paperless webserver starts its database and broker too, through the `Requires=` line.

I rebooted with a timer running on my PC: Vaultwarden and ntfy answered after 12 seconds, Uptime Kuma and Homepage after 14, and Paperless, which waits for its database, after 35. With linger off, nothing started for the 7 minutes I waited, until I logged in.

## Step 4: Automatic updates (instead of Watchtower)

The original Watchtower (containrrr/watchtower) was archived on GitHub on December 17, 2025. A fork is maintained (nicholas-fedor/watchtower), but Podman has its own updater built in, so Watchtower stays behind. Every Quadlet file with `AutoUpdate=registry` gets checked against the registry for a newer image under the same tag.

```bash
grep AutoUpdate ~/.config/containers/systemd/*.container
grep -L AutoUpdate ~/.config/containers/systemd/*.container
```

Six of my files have the line. `grep -L` lists the two that don't, the Paperless database and its broker. I left those off on purpose, because a new database version can change how its files are stored, so you update it by hand after a backup.

Switch on the timer (now and at every boot) and see when it runs next:

```bash
systemctl --user enable --now podman-auto-update.timer
systemctl --user list-timers podman-auto-update.timer
```

Mine said 1 hour 27 minutes, just after midnight.

To check without changing anything, and then to run it by hand:

```bash
podman auto-update --dry-run --format "table {{.Unit}}\t{{.Updated}}"
podman auto-update --format "table {{.Unit}}\t{{.Updated}}"
```

The dry run says `pending` for apps with a newer image and `false` for the rest. To have an update to show, I put ntfy one version back first:

```bash
podman pull docker.io/binwiederhier/ntfy:v2.38.3
podman tag docker.io/binwiederhier/ntfy:v2.38.3 \
docker.io/binwiederhier/ntfy:latest
systemctl --user restart ntfy
podman exec ntfy ntfy --version
```

The update then downloaded three new images (ntfy, plus Homepage and the Paperless webserver, which had new versions out by then) and said `true` for each. `podman exec ntfy ntfy --version` went from 2.38.3 to 2.38.4, and ntfy's messages were still there.

### Rollback

Watchtower never had a rollback. Podman's updater puts the old image back by itself when the new one fails to start, but only if it can see the failure. That's the `HealthCmd` line plus `Notify=healthy`. Without `Notify=healthy`, I tested it, a broken image that runs but fails its check, or exits at once, is reported `true` and stays broken. In my files only ntfy has both `AutoUpdate` and `Notify=healthy`, so add `Notify=healthy` to your own apps that have a working health check (their start then waits until the first check passes).

This is how I tested it safely, with a tiny page called hello that says Version 1. `~/hello/Containerfile`:

```dockerfile
FROM docker.io/library/busybox
COPY index.html /www/index.html
CMD ["httpd", "-f", "-p", "80", "-h", "/www"]
```

`~/hello/index.html` is one line that says Version 1. I built it once with `podman build -t hello .` and ran it from `~/.config/containers/systemd/hello.container`:

```ini
[Unit]
Description=Demo page for the rollback test

[Container]
ContainerName=hello
Image=localhost/hello:latest
PublishPort=8099:80
HealthCmd=wget -q -O /dev/null http://localhost/
HealthInterval=5s
Notify=healthy
AutoUpdate=local

[Service]
Restart=always

[Install]
WantedBy=default.target
```

`AutoUpdate=local` checks for a newer image built on this server instead of the registry. Then I broke the next version on purpose by changing the Containerfile's last line to:

```dockerfile
CMD ["sh", "-c", "exit 1"]
```

```bash
cd ~/hello
podman build -t hello .
podman auto-update --format "table {{.Unit}}\t{{.Updated}}"
```

The hello line said `rolled back`, and the page still said Version 1.

## Step 5: Remove Docker

Check what you have first:

```bash
dpkg -l | grep -iE 'docker|containerd'
```

Mine came from Docker's own repository, so the packages start with `docker-ce`. `apt purge` removes the packages and their settings:

```bash
sudo apt purge docker-ce docker-ce-cli containerd.io \
docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
```

If you installed Ubuntu's packages instead, that's `sudo apt purge docker.io docker-compose-v2` (and `docker-compose` if you have the old one). Afterwards `sudo apt autoremove` lists what's left over. Read the list before you say yes.

Until now Podman was using runc, the small program that starts each container, and that copy came with Docker's packages. apt installs crun, another program for the same job, by itself (it's in apt's list of packages to install). Right after, `podman ps` prints `OCI Runtime runc is in use by a container, but is not available` above your apps, which are all still Up. It's harmless and goes away after a reboot.

```bash
podman ps --format "table {{.Names}}\t{{.Status}}"
```

Docker also leaves its old files behind. On my server `/var/lib/docker` was 72M and `/var/lib/containerd` was 7.3G:

```bash
sudo du -sh /var/lib/docker /var/lib/containerd
```

Before you delete them, check that every app opens and has its data, because this can't be undone:

```bash
sudo rm -rf /var/lib/docker /var/lib/containerd /etc/docker
sudo reboot
```

After the reboot, log back in:

```bash
docker ps
podman ps --format "table {{.Names}}\t{{.Status}}"
```

`docker ps` says command not found, and `podman ps` lists all 8 containers Up with no runc error.

### podman compose after Docker is gone

The Docker Compose program went with Docker, so `podman compose` now fails with `looking up compose provider failed` and `7 errors occurred`. The apps don't need it any more (Quadlet runs them), but it's handy for testing a new app from its compose file before you write its Quadlet file. Ubuntu's own package brings it back without Docker:

```bash
sudo apt install --no-install-recommends docker-compose-v2
podman compose version
```

That's one package, Docker Compose 2.40.3.

## Step 6: A web page for your containers

Cockpit is a free web page for managing a Linux server, and cockpit-podman adds a page for containers. With no recommended extras, apt skips NetworkManager, which this server doesn't use (11 packages, a 5,361 kB download):

```bash
sudo apt install --no-install-recommends cockpit cockpit-podman
```

Open `https://your-server:9090`. The first time, your browser warns about the certificate Cockpit makes for itself, which on your own server you can click through. Log in with your normal user (not root), and the Podman page shows your containers with Stop, Start and the Logs tab. Cockpit says it's in limited access mode, which is fine here: your rootless containers belong to your user, so you don't need admin rights to manage them.

## What doesn't move cleanly

### Not lowering the port limit

The port setting from Step 2 lets any program on the server open ports 80 to 1023. If you don't want that, skip the `99-rootless-ports.conf` file and give Caddy ports above 1024 instead. In `caddy.container`, change the left numbers of the two PublishPort lines, for example:

```ini
PublishPort=8088:80
PublishPort=9443:443
```

Then you open Caddy as `https://your-server:9443`. Not 8443, because on my server ntfy already uses 8443. I kept port 80 in the lab, so I haven't run Caddy this way, and the http-to-https redirect in my Caddyfile would need the new port too.

### Visitors' addresses behind Caddy

A reverse proxy like Caddy passes each visit to the right app, and on rootless Podman it can't see who's visiting. On Docker, Caddy's log showed my PC's real address (`"remote_ip": "10.37.0.130"`). On rootless Podman every visit came from `10.89.3.3`, Podman's own network address, so tools that block or count visitors by address get the wrong one. Running the proxy as root is one way around that. I didn't do it here, because Caddy would then run as root again.

### Health checks built into images

Under Docker, Vaultwarden, Homepage, Paperless and Uptime Kuma showed `(healthy)`. Under Podman they show plain `Up`, because their images use the OCI format and Podman doesn't keep the health check built into those. Health checks you write yourself (ntfy's, the Paperless database's) still work. If you want one for the rollback, write it as `HealthCmd=` in the Quadlet file.

### Portainer, Arcane and Dockhand

Portainer's docs say it only supports Podman running as root ("Portainer with rootless Podman may work but is currently not officially supported"). If you use Arcane or Dockhand from my earlier videos, check their Podman support first. I haven't tested them on Podman.

## If something didn't work

| What you see | What it means |
|---|---|
| `connect: no such file or directory` on `/run/user/1000/podman/podman.sock` | Podman's socket isn't on: `systemctl --user enable --now podman.socket` (Step 1). |
| `address already in use` | Docker (or another container) still holds the port. Stop Docker first (Step 2). |
| An app starts empty | It got a new, empty volume. Check the name with `podman volume ls` against the Volume line or the compose folder name. |
| `permission denied` or `SQLITE_READONLY` | The folder belongs to root. `sudo chown -R you:you /opt/stacks`. |
| `cannot expose privileged port 80` | The port setting from Step 2, or use ports above 1024. |
| Everything stops when you log out | Linger is off: `sudo loginctl enable-linger you`. |
| Nothing comes back after a reboot | The apps still run from compose, or the Quadlet file has no `[Install]` section. |
| `short name: auto updates require fully-qualified image reference` | Put the registry in front of the image, like `docker.io/`. |
| `transient or generated` | Normal for Quadlet. Use `[Install]` and `daemon-reload` instead of `enable`. |
| `OCI Runtime runc is in use by a container, but is not available` | Docker's runc went with Docker. Reboot. |

## Lab note: https with a home CA

Vaultwarden's web vault refuses a plain http address, and the ntfy web app needs https for browser notifications, so my lab has its own CA and a certificate for the server's address, in `/opt/certs`:

```bash
sudo mkdir -p /root/labca /opt/certs && cd /root/labca
sudo openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -days 3650 -subj "/CN=Home Lab CA"
sudo openssl req -newkey rsa:2048 -nodes -keyout /opt/certs/homelab.key -out srv.csr -subj "/CN=<server-ip>"
printf "subjectAltName=IP:<server-ip>\nextendedKeyUsage=serverAuth\n" | sudo tee srv.ext
sudo openssl x509 -req -in srv.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out /opt/certs/homelab.crt -days 365 -extfile srv.ext
sudo chmod 644 /opt/certs/homelab.crt /opt/certs/homelab.key
```

The key is readable by every user on purpose, because several rootless containers read it. That's fine for a lab, but on a real server use a certificate from your reverse proxy instead. Import `ca.crt` into your PC's trusted root store. Caddy also needed `default_sni` with the server's address in its [Caddyfile](compose/homepage/Caddyfile), because a site opened by IP sends no name.

Two more lab values to change: the Paperless database password in [`compose/paperless/compose.yaml`](compose/paperless/compose.yaml) and [`quadlets/paperless-db.container`](quadlets/paperless-db.container) is the `paperless` from the Paperless example file, and `SIGNUPS_ALLOWED=true` in Vaultwarden should go to `false` once your account exists. [`compose/paperless/docker-compose.env.example`](compose/paperless/docker-compose.env.example) is my env file without its secret key.
