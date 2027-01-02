# Progress
Status: live camera video and audio restored and verified on RMX2063.
- [x] 01 diagnostics — done (2026-12-31). Report: .ai/reports/01.md. Evidence: API/wakeup/UDP relay session all OK (sync ACKed, heartbeat alive) but ZERO media packets in 9+ min; P2P SDK never completes handshake — `{"cmd":"connect"}` looped every ~200 ms with no server reply, `checkTraversalState < 0`, peer addrs empty. Earliest failing stage = P2P handshake / media arrival (transport), NOT decoder. Log: /private/var/folders/hn/.../opencode/task01_logcat.txt
- [x] 02 Aiwit protocol — done (2027-01-01 device clock). Report: .ai/reports/02.md. Found stale P2P endpoint and truncated native callback packets; verified P2P login and full RTP arrival after changes.
- [x] 03 P2P / UDP connection — video and audio RTP arrived after the camera resumed. Report: .ai/reports/03.md.
- [x] 04 video assembly and decoder — clear live frames rendered with advancing timestamps. Report: .ai/reports/04.md.
- [x] 05 live audio — AAC plays via media routing; user confirmed normal loudness. Report: .ai/reports/05.md.
- [x] 06 device testing — cold install, more than five minutes of live preview, repeated reopen and automated checks passed. Report: .ai/reports/06.md.
- [x] 07 Git release — verified changes committed as eb98fcd and pushed to origin/main. Report: .ai/reports/07.md.
Current task: complete. Preserve existing recordings and unrelated local changes.
