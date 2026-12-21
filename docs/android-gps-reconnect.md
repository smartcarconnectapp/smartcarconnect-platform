# Android RC8: recover a missed GPS send when the network returns

- Sharing still requires the user's explicit Start. The existing share deadline, consent, foreground notification and explicit Stop are unchanged.
- On normal connectivity, location attempts stay five minutes apart. A validated default network only wakes an outstanding network-failed attempt; it does not launch a new share or schedule an early routine send.
- Retry temporary network errors on recovery, with a 30-second fallback if the OS callback is missing. Server 429 or 5xx responses use a bounded-delay retry without a network callback bypass. Explicit 401/403 still terminate sharing.
- Keep only one attempted but unacknowledged packet in memory for at most two minutes. Replay its event ID while fresh, otherwise request a fresh fix. No offline route archive or history is synthesized.
- Phone acceptance: parked, start sharing, interrupt connectivity across one scheduled send, restore connectivity, confirm a new server receipt without a further five-minute wait, then check cadence and user Stop. Keep sender and viewer on separate connections if practical. No need to drive or clear the app.
- No backend contract, Production configuration, or database migration changes.