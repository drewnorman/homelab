# Media and downloads

## Request and import media

Use Seerr at `https://catalog.lab.example.org` to request a movie or select the
seasons you want. In Seerr's **Users** settings, grant **Auto-Approve Movies**
and **Auto-Approve Series** to household requesters individually. Seerr then adds
the title immediately and shows when it becomes available in Jellyfin.

Open the title's Radarr or Sonarr link from Seerr and use **Interactive Search**.
The [media integration bootstrap](../nix/hosts/core/media-integrations.nix) disables search on approval and configures the
Prowlarr sync profiles and Arr indexers for interactive search only. This also
disables RSS grabs for existing monitored titles. The selected torrent still
goes to qBittorrent and imports normally.

- **Household Movies 1080p** is Seerr's movie default. Choose a 1080p WEB-DL
  or Blu-ray encode first, with 720p or SD available for older titles. H.264
  with AAC is a starting point for broad playback compatibility.
- **Household Movies 4K** is a per-movie choice in Radarr. Compare the size of
  2160p HEVC encodes and check Jellyfin **Playback Info** on the devices that
  will play them. HDR and Dolby Vision support depends on the client.
- **Household TV Season Packs** is Seerr's TV default. Search from the season
  row for a complete 720p pack or an SD fallback. Verify the episode coverage
  and total size before grabbing. A complete 1080p pack can be selected as a
  manual exception. Leave a season waiting when the results only offer
  individual episodes or partial packs.

For each grab, compare the tracker, release group, and seeders as well as the
reported source and size. Profile rejection reasons are visible during
interactive search. The three household profiles have upgrades disabled.

## English subtitles

Jellyfin Web defaults to **Normal**, bold white text with a **Uniform** black
outline and a 55% black backdrop. **Auto** uses the custom text renderer on LG
webOS and PS4. Reopen the app or reload the browser after an update. Preferences
already saved on that device take precedence. To adjust them, open **Settings →
Subtitles**. Leave burn-in on **Auto** and **Always burn in subtitles when
transcoding** off. Native clients manage their own appearance.

Jellyfin normally selects an external English SRT before embedded PGS. A saved
track choice or **Off** can take precedence. PGS and VobSub are images, and
ASS can specify its own styling. The player cannot restyle burned-in text.

The [Jellyfin service](../nix/hosts/core/jellyfin.nix) mounts two read-only web
assets built from the pinned package. The [build helper](../nix/modules/jellyfin-subtitles.mjs)
checks the preferences getter, saved overrides and script URL, then versions
the bundle URL for browser caches. If a Jellyfin update changes those hooks,
review the new client code and test a bright and a dark scene before rollout.
Rolling back the NixOS generation restores the previous web assets.

### What Bazarr does

[Bazarr startup](../nix/hosts/core/bazarr.nix) applies the
[subtitle settings](../nix/modules/bazarr-config.py) to an existing configuration
on every start, independently of access to Radarr and Sonarr credentials.
Embedded text (including ASS) counts toward English coverage. PGS and VobSub
stay in the video but no longer satisfy the search. For existing titles, scan
the movie or series in Bazarr, then search for missing English subtitles.
Use `Movie (Year).en.srt` next to `Movie (Year).mkv`. Confirm the language
before renaming a bare `.srt` and never overwrite an existing track.

Automatic downloads require a 70% movie or 90% episode match. Bazarr 1.6.2
tries audio synchronization at **90% or below**, so only the 90% boundary
overlaps for automatic episode downloads. Forced tracks and embedded extractions
are excluded. The score measures release matching, not timing accuracy.
ffsubsync prefers original-language audio, searches up to 60 seconds and
rejects corrections over 30 seconds or 5% rate change. Automatic upgrades are
off. Existing files are not automatically retimed by enabling this policy.

### Diagnose a late track

1. Record the selected audio, subtitle format, **Playback Info** method and
   transcode reasons. Compare the same SRT and audio on both players, including
   direct playback where possible. Check dialogue near the start, middle and
   end, then after seeking or resuming. Aim for less than half a second of
   error without growing drift.
2. Use a player offset for constant delay. For steady drift across players,
   try Bazarr audio sync on a backed-up SRT with framerate correction enabled.
   A sudden jump suggests a different cut. Search for the matching release.
   If only transcoding causes drift, compare playback with and without burn-in
   before editing the file. SRT can remove subtitle burn-in while video or
   audio codecs may still require transcoding.
3. Before bulk work, save a private inventory, source and destination names,
   checksums, original sidecars, Bazarr YAML and a consistent database backup
   outside the library. Test a few files sequentially and watch CPU and Jellyfin
   health. Keep the originals when the improvement is unclear. Rescan affected
   items in Bazarr and confirm Jellyfin lists English SRT after its library scan.

For rollback, restore the prior NixOS generation and the saved subtitle settings
with Bazarr stopped. The generation alone does not revert persistent YAML.
Reverse only the recorded renames and additions whose checksums still match,
restore any edited sidecars from backup, then restart Bazarr and rescan.
Preserve newer user edits and avoid replacing a live database for a file rename.

## qBittorrent

[The download service](../nix/hosts/core/qbittorrent.nix) runs
`qbittorrent-nox` with persistent settings under `/var/lib/qbittorrent`.
Radarr and Sonarr use `127.0.0.1:8080`. The Web UI listens only on
loopback and skips native authentication for local requests. Browser users
go through `torrents.lab.example.org` and need the `media` group in Authelia.
There is no VPN isolation for downloads.

## External storage

The VM root disk holds Jellyfin service data and application databases.
It defaults to 96 GiB (`core_vm_disk_gb` on `core_vm_storage`).
[OpenTofu](../terraform/core-vm.tf) attaches the external partition as
`scsi1` over root SSH with `qm set`. **The attachment uses `backup=0`.**
Back up SSD content separately from the VM.

[NixOS](../nix/hosts/core/storage.nix) mounts the ext4 filesystem by UUID
at `/srv/storage/external`.

| Directory on SSD | Used by |
| --- | --- |
| `media/` | Bind-mounted at `/srv/media` for Jellyfin, Radarr and Sonarr |
| `downloads/` | Bind-mounted at `/srv/downloads` for downloads and imports |
| `cameras/frigate/` | [Frigate recordings and exports](cameras.md#recordings-and-retention) |

### Replace the SSD

1. Back up the content and stop writers before exchanging disks. Confirm
   the replacement's ext4 filesystem and UUID with `ls -l /dev/disk/by-uuid`
   on Proxmox. Restore the directory structure and data.
2. Set the same `/dev/disk/by-uuid/…` path in `core_vm_media_disk_path`
   in the private OpenTofu inputs and `externalStorageDevice` in
   `.secrets/deployment.json`.
3. [Review and apply the attachment change](deployment.md#provision-the-vm).
   Verify the guest sees the expected UUID, then [deploy NixOS](deployment.md#deploy-lab-core).
   Frigate checks the mounted filesystem UUID before starting.
4. Check the mounts with `findmnt -T /srv/media` and `findmnt -T /srv/downloads`.
   Verify the movie and TV libraries at `/srv/media/movies` and `/srv/media/tv`,
   a download import and a playable camera recording.
