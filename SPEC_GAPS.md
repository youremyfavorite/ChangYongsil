# Device Protocol Facts Needed

Fill this file only with observed values. Do not infer from the `wnykq` category.

| Item | Observed value | Evidence |
|---|---|---|
| Exact model | `Smart IR` (product_name), product_id `ey1hp66jpfofo0r9`, category `wnykq`; physical model still TBD | tuyadevices.json export (2026-12-12) |
| Device ID | `eb5224…kpxn` (masked) | tuyadevices.json export |
| Local Key | Not stored here | Keep secret |
| IPv4 address | `172.30.1.79` — reachable after controller Wi-Fi change (ping ~3 ms from 172.30.1.85, 2026-12-12). Earlier probe the same day failed. Reserve it in DHCP | Export + LAN probe |
| MAC address | `d0:32:e7:xx:xx:xx` | ARP table on 172.30.1.85 |
| LAN protocol version | **`3.5` confirmed**: session-key negotiation and AES-GCM decrypt succeed with the exported Local Key | tinytuya 1.20.0 + PyCryptodome, 2026-12-12 |
| Discovery transport/port | TBD — no UDP 6666/6667/7000 seen in a 30 s listen even after reconnect; macOS app firewall was on, so result is inconclusive. Needs tcpdump (sudo) | Packet capture |
| Control transport/port | TCP 6668 open (6666/6667/6669/7000/80/443 closed). Device sends nothing unsolicited and keeps the socket open ≥8 s | TCP probe 2026-12-12 |
| DPS map | **201/202 scheme (tinytuya control_type 1)**: DP 201 = control JSON (write), DP 202 = learned code (report). Status query still refused (`json obj data unvalid`); DP 1–13 scheme gave no report | Interactive learning test 2026-12-12 |
| IR learn start command | `dp201 = {"control":"study"}` (exit: `{"control":"study_exit"}`). Controller LED did **not** blink in learning mode | Interactive learning test 2026-12-12 |
| IR learn result format | Unsolicited `protocol 4` push with `dps.202` = base64 of little-endian uint16 µs pulse/space durations. Sample: 192 chars → 72 pulses, header 8969/4532, valid NEC frame addr 0x78 cmd 0x1E plus repeat code; arrived ~14 s after study start | Interactive learning test 2026-12-12 |
| IR transmit command | **Confirmed (T07 pass)**: `dp201 = {"control":"send_ir","head":"","key1":"1"+<base64 learned code>,"type":0,"delay":300}` (264-byte JSON for the sample). Device ACKs with empty payload and sends no completion report; target appliance reacted (user-observed) | Transmit test 2026-12-12 23:48:51 |
| Maximum IR payload size | TBD | Experiment |

## Sub-devices in the export (cloud virtual remotes)

| Name | category | Keys (cloud `function`) | support_local |
|---|---|---|---|
| 프로젝터 | `infrared_projector` | Back, Down, Home, Left, Menu, Mute, OK, PowerOff, PowerOn, Right, Up, Volume+, Volume- | false |
| 소리 | `infrared_amplifier` | Next, Pause, Play, PowerOff, PowerOn, Previous, Volume+, Volume- | false |

Both have `parent` = the hub's Device ID. The export contains key *names* only, no IR payloads.

## Capture checklist

1. Start capture on the same LAN as the controller.
2. Restart/power-cycle the controller and record discovery traffic.
3. In the Tuya app, perform one status refresh and save the capture.
4. Start IR learning, send one remote-button press, wait for completion, save the capture.
5. Transmit one known learned command, save the capture.
6. Redact Local Key, tokens, and any account identifiers before sharing.

## 관찰: 연속 학습 시 두 번째 DP 202가 오지 않음 (2026-12-13, Hub 실기)
- 같은 연결에서 두 번째 `study` 이후 DP 202가 오지 않음 (DP 201 ack도 없음)
- 학습마다 새 세션으로 연결해도 재현됨 (세션당 1회 가설은 기각)
- Mac 시험(R1~R4) 결과 원인: 학습 밖에서 `study_exit`을 다시 보내면 이어지는 `study`가 코드를 보고하지 않음
- 드라이버는 시작 시 `study`만, 종료 시에만 `study_exit`을 보내도록 수정함
  - Hub에서 연속 3회 학습 성공을 확인함 (2026-12-13 17:00Z)

