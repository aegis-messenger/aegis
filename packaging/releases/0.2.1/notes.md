Aegis 0.2.1 adds WebSocket transport, contact requests by username and optional device-local app locking.

- Upgrade nodes and configure reverse proxies to forward WebSocket upgrades on `/ws`. App-to-node traffic uses WebSockets with the configured Tor route. Existing REST clients and archive replication remain compatible. GitHub release downloads and the public node directory use HTTPS.
- Find a verified @username in Contacts, send a request and accept it on the recipient’s device. Both users need 0.2.1. Existing usernames register their public contact encryption key after syncing. Each request carries its own signed MLS invitation inside an encrypted envelope.
- App lock in Settings supports 6–12 digit PINs. The app locks at startup and when backgrounded. Optional biometric unlock uses the OS prompt on Android 11+ with enrolled strong biometrics, iOS and macOS. PIN works on desktop without biometrics.
- Android signing certificate SHA-256: `686d2cfeacdddc14385dce7b5e0403d162536a0d41773b4be622bf3a6f72e200`. The 0.2.0 APKs share this key. Back up your recovery words and sync before switching from the temporary 0.1.0 signature.
- iOS requires signing and macOS is not notarized. Physical-device validation is pending.
