# Frigate and Thingino cameras

Open `https://cams.lab.example.org` as a member of `homelab_admins`. nginx
terminates HTTPS and checks access with Authelia. [Frigate](../nix/hosts/core/frigate.nix)
publishes its HTTP and RTSP ports only on loopback. Keep its unauthenticated
API and streams off the LAN. For off-site access, check the
[Tailscale cutover status](network.md#remote-access).

## Configure a camera

NixOS fills in the broker and camera addresses in the
[Frigate template](../nix/assets/frigate/config.yml) from
`.secrets/household-network.json`. Each service start overwrites
`/var/lib/frigate/config/config.yml`, including any edits made in the UI.
Edit the template and [deploy the guest](deployment.md#deploy-lab-core).
Frigate gets its RTSP credentials from `nix/secrets/frigate.yaml` through
a root-only environment file. Keep camera administrator credentials separate.

Use verified DHCP reservations for `frigate.camera1`, `frigate.camera2`
and `frigate.panV2`. The Pan v2 uses the same two H.264 streams as the v3
cameras and supports manual pan and tilt through Frigate's ONVIF controls.
Use URL-safe characters for the Pan v2 account so go2rtc and ONVIF can
share the credentials.

### Set up a Wyze v3 after flashing Thingino

1. Give it a stable address using the active DHCP service or a static camera
   configuration, and confirm its main and lower resolution RTSP streams in
   Thingino. Set both streams to H.264 if available, with the lower resolution
   stream at 5 fps. Set the main/substream bitrates to 2,500/500 kb/s and keep
   the main stream at 25 fps.
2. From `nix/`, use [SOPS](private-inputs.md#service-secrets) to edit
   `secrets/frigate.yaml`. Use the account under Thingino's **Settings →
   RTSP/ONVIF Access**. Keep the camera's root credentials separate.
   URL-encode reserved characters for go2rtc and keep values on one line.
3. Verify that the camera has `enabled: true` in the template and deploy.
   Use the main stream for recording and live viewing, and the lower
   resolution stream for detection. Match the aspect ratios where possible.
4. Confirm that the camera appears in Live and that a person, vehicle, cat,
   dog, or bird produces a playable Review item. Ordinary motion without a
   recognized object should not leave a recording.

## Recordings and retention

The default object list is `person`, `car` (including Frigate's default truck
mapping), `motorcycle`, `bicycle`, `bus`, `dog`, `cat`, and `bird`. Continuous and
general motion retention are disabled. Alert and detection clips, including
five seconds before and after each event, are retained for a rolling three
days. Frigate stores media at `/srv/storage/external/cameras/frigate` and will
not start if the external SSD is not mounted. Its configuration and database
stay under `/var/lib/frigate/config` on the VM disk. Exported clips are not
removed by the three-day retention policy.

## Troubleshoot stream stalls

Set `LAB_CORE_HOST` to the private VM address. Check the service, resource
use and [SSD mount](media.md#external-storage) with all cameras active.

```sh
ssh "root@$LAB_CORE_HOST" 'systemctl status podman-frigate --no-pager; podman stats --no-stream frigate'
ssh "root@$LAB_CORE_HOST" 'mountpoint /srv/storage/external; df -h /srv/storage/external'
```

Frigate uses the bundled go2rtc for live views. If detection falls behind,
reduce the substream resolution and check VM load.

Compare packet loss from each camera to the gateway and from the VM to
each camera. Change one radio or encoder setting at a time. Check Frigate
logs for reconnects, watch processed and skipped frames, and play back
recordings over a representative period. A short clean sample after lowering
the bitrate can miss intermittent restarts.

## Home Assistant integration

`lab-core` runs an authenticated Mosquitto broker on TCP port `1883` for
Home Assistant, Frigate, and the Thingino cameras. Each client has its own
password in `nix/secrets/mqtt.yaml`. The broker has no nginx route. Frigate's
MQTT settings live in the template. Its RTSP restream listens on host
loopback at port 8554 for Home Assistant live views.
Home Assistant includes the Frigate custom component from Nixpkgs.

On a fresh [Home Assistant](home-assistant.md) installation, configure both integrations.

1. In Home Assistant, add **Settings → Devices & services → Add integration →
   MQTT**. Use the lab-core address, port `1883`, username `homeassistant`, and the
   matching password from `nix/secrets/mqtt.yaml`. The [Frigate integration
   guide](https://docs.frigate.video/integrations/home-assistant/) requires this
   shared broker.
2. On each Thingino camera, set `ha.mqtt.host` to the lab-core address and
   `ha.mqtt.username` and `ha.mqtt.password` to that camera's dedicated MQTT
   account in `/etc/thingino.json`. Set `ha.enabled` to `true` and
   `ha.enable_live_view`, `ha.enable_ota`, and `ha.enable_reboot` to `false`,
   then restart `/etc/init.d/S93ha`. Frigate supplies live video. The [Thingino
   guide](https://github.com/themactep/thingino-firmware/blob/master/docs/homeassistant.md)
   describes the discovery entities and commands.
3. In Home Assistant, add the **Frigate** integration with
   `http://127.0.0.1:8971` as its URL. Its packaged component is installed by
   NixOS, so HACS is not required. Confirm all cameras show live video, object
   events, and recordings. Thingino's discovered devices provide motion and
   hardware controls.

Keep `nix/secrets/mqtt.yaml` encrypted when editing credentials. If a password
changes, redeploy NixOS and update the matching Home Assistant or Thingino
client. The Frigate integration uses its own MQTT account automatically.
