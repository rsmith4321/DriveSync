# ShootCal Backup website

Live at https://backup.shootcal.com/ (Cloudflare Worker `shootcal-backup-site`). The old drivesyncapp.com address redirects there.

The production document root is `website/public`. The landing page and setup guide ship as static HTML. The site works without JavaScript and uses a local script for the optional appearance toggle.

Preview from the repository root:

```sh
python3 -m http.server 8090 --bind 127.0.0.1 --directory website/public
```

Open [the landing page](http://127.0.0.1:8090/) and [the setup guide](http://127.0.0.1:8090/setup/).

When changing the public release, update the release links, compatibility text, and SoftwareApplication metadata in `public/index.html` and the setup page. Screenshot assets come from the app with sample folders and filenames.
