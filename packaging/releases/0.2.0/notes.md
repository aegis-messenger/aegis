Aegis 0.2.0 is a test-network messenger prototype for verifiable chat and media recovery. A synchronized second archive can serve confirmed history after the first archive shuts down. Recovery requires the 24 words. Resuming an existing MLS chat from a fresh device requires admission by the creator’s active device.

- Dense invitation PNGs use direct grid decoding when the photographic QR detector misses the exported image.
- A restored device can open a fresh direct chat with the same contact using a new QR invitation while retaining its old history.
- Link a miner in Profile → Wallet to receive future block rewards.
- Settings → Updates can check GitHub daily and download verified builds through the configured network route. On Linux and Windows, restart to activate. Android requires system installation approval. On macOS open the downloaded bundle. iOS requires developer signing.
- Linux archive operators can enable daily stable updates with `sudo systemctl enable --now aegis-node-update.timer`.
- Release CI runs the two-archive recovery test three times, verifies delivery after rejoining and records timing and storage measurements. Physical Android testing is pending.
- The separate attachment experiment compares two local HTTP blob stores with inline storage. The production protocol still stores encrypted media in blocks.

Android 0.1.0 used a temporary CI certificate. Save the recovery words and confirm a reachable synchronized archive before switching signing keys. Uninstalling clears device-local data, including the MLS device state and unsent messages.

Android release certificate SHA-256 from 0.2.0: `686d2cfeacdddc14385dce7b5e0403d162536a0d41773b4be622bf3a6f72e200`.
