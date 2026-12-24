# Home Assistant

Use the native Home Assistant login at `https://house.lab.example.org`.
`assistant.lab.example.org` redirects there. [nginx](../nix/hosts/core/ingress.nix)
allows loopback, Trusted and Tailscale clients. For live video and events,
[set up MQTT and Frigate](cameras.md#home-assistant-integration).

## Dashboard and phone alerts

Home Assistant manages the default Overview dashboard and UI automations.
NixOS adds a separate household dashboard and alerts from two SOPS-encrypted
files, `nix/secrets/household-status.enc` and `nix/secrets/household-automations.enc`.
The guest decrypts them at activation. Edit plaintext only in private working
files and re-encrypt before committing. Keep device names, presence rules,
notification targets and recovery details private.

## TV status and YouTube

The [TV status integration](../nix/hosts/core/home-assistant.nix) uses a
[forced-command SSH key](../nix/assets/homeassistant/cat-tv-status-authorized-key)
that cannot open a shell or forward connections. The private key lives in
`nix/secrets/cat-tv-status.yaml`. Set `catTv.host` and the verified
`catTv.hostKey` in `.secrets/household-network.json` for host verification.

The [YouTube OpenTofu root](../terraform/youtube/) enables the YouTube Data
API and creates a key restricted to that API. Copy
`terraform/youtube/terraform.tfvars.example` to a new private
`terraform/youtube/terraform.tfvars` and set `project_id`. Keep the existing
project on upgrades. Follow the [state precautions](deployment.md#opentofu-state)
and run from the repository root.

```sh
tofu -chdir=terraform/youtube init -backend-config=../../.secrets/gcs.tfbackend
tofu -chdir=terraform/youtube plan
```

After reviewing and applying the plan, store the sensitive `cat_tv_api_key`
output as `youtube-data-api-key` in the encrypted `nix/secrets/youtube.yaml`.

## Local voice

[Wyoming services](../nix/hosts/core/voice.nix) run on `lab-core`. Keep
`core_vm_cpu_type = "host"` unless the replacement exposes the AVX features
required by openWakeWord. The House USB Mic satellite needs an ALSA capture
device in the guest.

Set `PROXMOX_SSH_HOST`, `LAB_CORE_HOST` and `CORE_VM_ID` from the private
OpenTofu inputs. Connect the microphone or speakerphone and check its USB ID
and the VM's existing assignments.

```sh
ssh "root@$PROXMOX_SSH_HOST" "lsusb; qm config $CORE_VM_ID"
```

If `usb0` is free, replace `vvvv:pppp` with the vendor and product ID.
Use another free slot if needed.

```sh
ssh "root@$PROXMOX_SSH_HOST" "qm set $CORE_VM_ID -usb0 host=vvvv:pppp,usb3=1"
ssh "root@$LAB_CORE_HOST" 'lsusb; arecord -l; systemctl status wyoming-satellite --no-pager'
```

If capture is available but the satellite did not start after hotplug, run
`systemctl start wyoming-satellite` on the VM. Supply the custom openWakeWord
model for “Hey Rudy” (`hey_rudy`) as a `.tflite` file under
`/var/lib/wyoming/openwakeword/custom/`. Add the Wyoming services in Home Assistant.

| Service | Endpoint |
| --- | --- |
| House USB Mic satellite | `tcp://127.0.0.1:10700` |
| openWakeWord detection | `tcp://127.0.0.1:10400` |
| faster-whisper speech recognition | `tcp://127.0.0.1:10300` |
| Piper speech synthesis (`en_US-joe-medium`) | `tcp://127.0.0.1:10200` |
