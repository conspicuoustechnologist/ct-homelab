# ct-homelab

Homelab config for a Raspberry Pi 5 running Nginx Proxy Manager, nginx, and Pi-hole in Docker Compose, with Claude Code as a persistent SSH-accessible dev environment.

Nginx Proxy Manager (NPM) is the front door: it owns ports 80 and 443 and routes by hostname. nginx serves the static sites behind it. Each service added after that gets its own `compose.<service>.yml`, pulled in with `include:`, which needs Docker Compose v2.20 or newer.

Full walkthrough: [Part 1 — Local Webserver](https://www.conspicuoustechnologist.com/2026/08/homelab-local-webserver/) (all parts at [conspicuoustechnologist.com](https://www.conspicuoustechnologist.com))

## Fresh install

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/conspicuoustechnologist/ct-homelab/main/bootstrap.sh)
```

Don't pipe it into `sh`: bootstrap needs bash, and it needs the keyboard for its prompt.

Bootstrap will pause and ask you to review `.env` before starting the stack. Set `NO_PROMPT=1` to skip:

```bash
NO_PROMPT=1 bash <(curl -fsSL https://raw.githubusercontent.com/conspicuoustechnologist/ct-homelab/main/bootstrap.sh)
```

On a fresh Pi, bootstrap finishes before starting the services, because your login can't use Docker until you log out and back in. Do that, then:

```bash
cd ~/ct-homelab && docker compose up -d --build
```

Then set up [Nginx Proxy Manager](#nginx-proxy-manager). Your sites and the Pi-hole admin page don't load until you do.

## Nginx Proxy Manager

Open `http://npm.ct.home:81`, or `http://<pi-ip>:81` if that name doesn't resolve yet. The first visit asks you to create your admin login. There is no default password.

Then go to **Hosts > Proxy Hosts** and add two entries, both with the scheme `http`:

- `pihole.ct.home`, forwarded to `pihole`, port `80`. Turn on **Websockets Support**.
- `*.ct.home`, forwarded to `nginx`, port `80`.

Use your own domain if it isn't `ct.home`. The wildcard sends every other name to nginx, which already knows which site is which, so there is nothing to add here when you add a site. An exact name always wins over the wildcard.

NPM keeps all of this in `npm/`, which isn't in git. `backup.sh` saves it and `restore_npm.sh` brings it back.

### Updating NPM

`NPM_VERSION` in `.env` is an exact version, so NPM never updates on its own. It also has to match the NPM database, which is why a restore uses the version in your backed-up `.env`. To update:

1. Run `bash ~/ct-homelab/backup.sh`, so you can go back if the update goes wrong.
2. Change `NPM_VERSION` in `~/ct-homelab/.env`.
3. Download and start it. It can take a minute or two to come up:

   ```bash
   cd ~/ct-homelab
   docker compose pull npm
   docker compose up -d npm
   ```

4. Run `bash ~/ct-homelab/backup.sh` again, so your backup matches the new version.

To go back, set `NPM_VERSION` to the old number and run `restore_npm.sh` with the backup you made in step 1.

## Managing sites

Add a new site (prompts for any missing values):

```bash
bash ~/ct-homelab/add-site.sh [name] [host] [dir]
```

Creates the nginx config template, updates `docker-compose.yml` and `.env`, creates the content directory, adds a Pi-hole DNS record, and optionally clones a git repository into the site directory. Run `docker compose up -d --build` after to apply.

Remove a site:

```bash
bash ~/ct-homelab/remove-site.sh [name]
```

Removes config, `.env` vars, and the Pi-hole DNS record. Prompts separately before removing site file content.

## Backup

```bash
bash ~/ct-homelab/backup.sh
```

Saves a timestamped Pi-hole Teleporter zip, a timestamped archive of the NPM data with its version in the name, and copies of `.env`, `docker-compose.override.yml` (if present) and the nginx templates for sites you added to `BACKUP_DIR` (default: `~/ct-homelab/backups/`). Keeps the last 5 of each. It asks for your sudo password, because the NPM data belongs to root, and it stops NPM for a few seconds to copy its database, so your sites blink. DNS stays up. Move backups off the Pi — if the Pi dies, the backup directory goes with it.

Override the backup location:

```bash
BACKUP_DIR=/mnt/nas/backups bash ~/ct-homelab/backup.sh
```

## Restore

To rebuild on a new SD card, you need your backups on another computer. Replace `<user>` and `<pi-ip>` with your own.

1. **Log in.** The new card has a new fingerprint, so clear the old one first. If your key isn't one of SSH's default names, add `-i ~/.ssh/<key>` to every `ssh` and `scp` below, or set it for `<pi-ip>` in `~/.ssh/config`.

   ```bash
   ssh-keygen -R <pi-ip>
   ssh <user>@<pi-ip>
   ```

2. **Run bootstrap** (see [Fresh install](#fresh-install)). When it stops at "Review your config", leave it there.

3. **Copy the backups over.** In a second terminal on the other computer:

   ```bash
   scp -r backups <user>@<pi-ip>:ct-homelab/
   ssh <user>@<pi-ip> cp ct-homelab/backups/.env.backup ct-homelab/.env
   ```

4. **Finish bootstrap.** Press Enter in the first terminal, then log out and back in.

5. **Restore everything**, using the name of your own Pi-hole zip:

   ```bash
   cd ~/ct-homelab
   bash restore_all.sh backups/pihole-YYYY-MM-DD-HHMMSS.zip
   ```

6. **Set your Samba password.** It is never backed up:

   ```bash
   sudo smbpasswd -a $(whoami)
   ```

`restore_all.sh` restores `.env` first (other scripts depend on it), then NPM, starts the containers, then restores Pi-hole, Claude config, and Samba. It uses the newest NPM backup, and stops to ask if that backup was made on a different version than `NPM_VERSION`.

Or run them individually:

```bash
cd ~/ct-homelab
bash restore_env.sh                   # .env + docker-compose.override.yml + added sites' nginx templates + recreate site content directories
bash restore_npm.sh                   # NPM data, newest backup unless you name one
docker compose up -d --build          # Pi-hole must be running for the next step
bash restore_pihole.sh <backup.zip>   # Pi-hole Teleporter backup + local DNS files
bash restore_claude.sh                # Claude config from GitHub
bash restore_samba.sh                 # Samba file sharing
```

`restore_env.sh` reads `BACKUP_DIR` from the environment (default: `~/ct-homelab/backups/`) — set it if your backup is in a non-default location. Both pihole and claude scripts prompt interactively.

**Not in any backup:** the content of your sites, SSH keys, cloud credentials (such as `~/.aws`), Samba files and shell history. Copy those yourself.

## Update

```bash
cd ~/ct-homelab && git pull && docker compose up -d --build
```

Don't run `docker compose down` first. It stops Pi-hole, and if your Pi uses itself for DNS, it can't download anything until Pi-hole is back.

If you are coming from a version without Nginx Proxy Manager, nginx still holds port 80, so stop it before NPM starts:

```bash
cd ~/ct-homelab && git pull
docker compose pull npm
docker compose stop nginx
docker compose up -d --build
```

Your sites are down until you add the two entries in [Nginx Proxy Manager](#nginx-proxy-manager). DNS drops for a few seconds while Pi-hole restarts with its new settings.

## Configuration

### bootstrap.sh

Bootstrap resolves configuration in this order:

1. **Env vars passed at runtime** — highest priority
2. **Existing `.env`** — if the file already exists, bootstrap reads values from it and skips writing it again
3. **Auto-detected or built-in defaults** — `PI_IP` falls back to `hostname -I`; `MAIN_SITE_IP` defaults to `PI_IP`

Override defaults with env vars at runtime:

```bash
HOMELAB_DIR=~/my-homelab MAIN_SITE_DIR=~/my-sites MAIN_SITE_HOST=mysite.home bash <(curl -fsSL https://raw.githubusercontent.com/conspicuoustechnologist/ct-homelab/main/bootstrap.sh)
```

You can also pass `HOMELAB_DIR` as a positional argument:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/conspicuoustechnologist/ct-homelab/main/bootstrap.sh) ~/homelab
```

### .env

Created automatically by bootstrap on first run. Edit it to change any values — bootstrap will not overwrite it on subsequent runs:

```bash
cp .env.example .env
vi .env
```

```bash
TZ=America/Denver
HOSTNAME=raspberrypi
DOMAIN=ct.home
MAIN_SITE_HOST=conspicuoustechnologist.ct.home

# PI_IP: your Pi's static IP (run: hostname -I)
PI_IP=
# PIHOLE_WEBPASSWORD: admin UI password
PIHOLE_WEBPASSWORD=
PIHOLE_HOST=pihole.ct.home

NPM_HOST=npm.ct.home
NPM_VERSION=2.17.1
```

## Manual setup

See the [full walkthrough](https://www.conspicuoustechnologist.com/2026/08/homelab-local-webserver/) for step-by-step instructions.

## Structure

```
ct-homelab/
  bootstrap.sh              # fresh Pi setup -- run once
  add-site.sh               # add a new site to the stack
  remove-site.sh            # remove a site from the stack
  backup.sh                 # Pi-hole, NPM, .env, and site config backup
  restore_all.sh            # restore everything (runs all the restore scripts below)
  restore_env.sh            # restore .env + docker-compose.override.yml + recreate site directories
  restore_npm.sh            # restore NPM data from a backup
  restore_pihole.sh         # restore Pi-hole from Teleporter backup
  restore_claude.sh         # restore ~/.claude config from GitHub
  restore_samba.sh          # reinstall and configure Samba
  docker-compose.yml        # NPM and nginx, includes the rest
  compose.pihole.yml        # Pi-hole
  .env.example              # copy to .env, fill in your values
  npm/                      # NPM data (gitignored)
  nginx/
    Dockerfile              # FROM nginx:alpine -- extend as needed
    templates/              # envsubst config templates (one per site)
      main-site.conf.template
```

## Deploying the site

From your dev machine, after building:

```bash
rsync -avz --delete your-output-dir/ $HOSTNAME:$MAIN_SITE_DIR/
```

For a one-command deploy, add this to your dev machine's `.zshrc` — adjust the site path, build command, and output directory for your setup:

```bash
deploy_pi() {
  ( cd /path/to/your/site && \
    your-build-command && \
    rsync -avz --delete your-output-dir/ $HOSTNAME:$MAIN_SITE_DIR/ && \
    ssh $HOSTNAME 'docker restart nginx' )
}
```

Then `source ~/.zshrc` and `deploy_pi` builds, deploys, and restarts nginx in one shot.

Build your site however you build it, then sync the output dir to `$MAIN_SITE_DIR` on the Pi.

**Hugo:** to preview drafts or future-dated posts on the Pi, add `-D --buildFuture` to your build command — Hugo excludes both by default:

```bash
hugo build -D --buildFuture
```
