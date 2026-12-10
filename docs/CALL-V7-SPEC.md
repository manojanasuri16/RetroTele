# Telegram call library "7.0.0" (tgcalls InstanceV2Impl, signalling V1): relay-only voice client feasibility spec

Researched 2026-12-10. Companion to CALL-277-SPEC.md (2.7.7, working) and CALL-VERSIONS.md.

## 0. Sources, pinning, and why this is needed now

- AUTHORITATIVE for this spec: TelegramMessenger/tgcalls commit **545f5ae599f8282e1ae3f38aaff166d179d75703** (same pin as CALL-277-SPEC.md). "pin:" = a line in that commit (raw.githubusercontent.com/TelegramMessenger/tgcalls/545f5ae.../tgcalls/<file>).
- CROSS-CHECKED against **39ff49740cc659756e7fd94b61fca0528c06d825** (2026-11-28), the tgcalls commit tdesktop `dev` pins since its commit e314713dd3 of 2026-12-03 "Update tgcalls and tg_owt to WebRTC M159". "pin39:" = a line there. Everything this spec relies on is unchanged between the two (checked: version map, V1 framing, InitialSetup roles, Opus ptime/bitrate, DTLS/SCTP setup, 20 s timeout). The tgcalls commit tdesktop now points at **deletes InstanceImpl.cpp/.h** (GitHub compare 545f5ae...1559f6d: "tgcalls/InstanceImpl.cpp removed"), and tdesktop e314713dd3 removes `Register<tgcalls::InstanceImpl>()` from calls_call.cpp. So **a current Telegram Desktop offers only 7.0.0, 8.0.0, 9.0.0, 10.0.0, 11.0.0, 12.0.0, 13.0.0** (InstanceV2Impl + InstanceV2ReferenceImpl, calls_call.cpp:77-78). That matches the tester's peer. Other clients will probably follow. 2.7.7 has no future.
- libwebrtc DTLS details come from webrtc-sdk m125_release `rtc_base/openssl_stream_adapter.cc` ("osa125:") and desktop-app/tg_owt master (2026-12-09, M159) `src/rtc_base/openssl_stream_adapter.cc` ("osaM159:"). Telegram's Android/iOS forks of WebRTC were not read: **unverified** for them.
- Not read at all: iOS (TelegramUI) version lists; the server's version-selection rule.

### Which version: **7.0.0**
`signalingProtocolVersion()` (pin:78-94, pin39:81-97):

| version | signalling framing | gzip | SCTP for signalling | class |
|---|---|---|---|---|
| **7.0.0** | V1: `EncryptedConnection::encryptRawPacket` (one JSON message per packet, no acks) | no | no | InstanceV2Impl |
| 8.0.0, 9.0.0 | V2: EncryptedConnection reliable messages (seq/ack/resend), custom type 127 | no | no | InstanceV2Impl |
| 12.0.0, 13.0.0 | V3: gzip, then encryptRawPacket, **over SCTP** (SignalingSctpConnection) unless the server sets `network_signaling_nosctp` | yes | yes | InstanceV2Impl |
| 10.0.0, 11.0.0 | ReferenceImpl (full PeerConnection, SDP) | - | - | InstanceV2ReferenceImpl |

Transport and media are **the same for all InstanceV2Impl versions** (NativeNetworkingImpl: ICE + DTLS-SRTP + SCTP data channel). Only the signalling framing differs, and 7.0.0's is the smallest. tgcalls' own new CompatSignalingFraming.h (pin39, lines 9-24) confirms: "V1 (7.0.0): encryptRawPacket, no compression, no SCTP". 7.0.0 is in every known client list (Android at pin: 2.7.7, 5.0.0, 7-13, plus 18/19 on arm64; tdesktop dev: 7-13). 8.0.0 is a cheap add-on (sec. 9).

**Server override (main unknown):** the custom parameter `network_kcp_experiment` moves ANY version to V3 (SCTP + gzip signalling) (pin:947-949; CompatSignalingFraming.h: "network_kcp_experiment moves any version to V3 ... the peer gets the same custom parameters"). `network_use_mtproto` replaces DTLS-SRTP with EncryptedConnection framing (pin NativeNetworkingImpl.cpp:524-536,661-672; pin39:176-178 calls it "13.0.0's mtproto media transport"). The values come from `phoneCall.custom_parameters` (DataJSON; tdesktop calls_call.cpp:1161-1163). **What the server sends today is unverified.** The prototype must log it (sec. 10).

## 1. End-to-end flow (after phoneCall with key arrives)

Inputs are the same as 2.7.7: 256-byte key K, isOutgoing, `connections` (phoneConnection reflectors with peer_tag). Protocol advert: `phoneCallProtocol flags udp_p2p=0 udp_reflector=1 min_layer=65 max_layer=92 library_versions=["7.0.0"]` (or ["2.7.7","7.0.0"]; see sec. 8 WP9). Build the instance with the version the server put in `phoneCall.protocol.library_versions[0]` (tdesktop calls_call.cpp:1169-1173). udp_p2p=0 -> the peer's `enableP2P=false` -> it gathers relay (reflector) candidates only (pin NativeNetworkingImpl.cpp:596-602).

Timeline (InstanceV2ImplInternal::start pin:978-1170; beginSignaling pin:1310-1333):
1. Both: SIGNALING EncryptedConnection over K (x = 128 + (isOutgoing?0:8) to send), same keys/AES-CTR as 2.7.7 (EncryptedConnection.cpp pin:119-155).
2. **Caller** sends `InitialSetup` and then its `NegotiateChannels` offer at once (pin:1329-1331). **Callee** sends its `InitialSetup` only after it has received the caller's (pin:1712-1714), and its own offer after it has processed a NegotiateChannels message (pin:1733).
3. Reflector ports come up (same HELLO/READY as 2.7.7, same ReflectorPort.cpp). Each gathered candidate is sent as a `Candidates` signalling message with ONE candidate (sendCandidate pin:1915-1937). The peer holds received candidates until it has the remote InitialSetup (`_handshakeCompleted`, pin:1736-1747, commitPendingIceCandidates).
4. ICE over the reflector. Caller = CONTROLLING (pin NativeNetworkingImpl.cpp:651). ICE pwd/ufrag come from InitialSetup, not from the candidate message.
5. When ICE is writable, **DTLS 1.2 handshake** on the same path (cricket::DtlsTransport, pin:675-682). SRTP keys come from the DTLS exporter.
6. The peer counts itself "connected" only when ICE is Connected/Completed **and** the DtlsSrtpTransport is writable (UpdateAggregateStates_n pin:1011-1045). Then it starts SCTP (data channel) and sends SRTP audio.
7. Media: SRTP (AES_CM_128_HMAC_SHA1_80 once we force it), Opus PT from negotiation, the SSRCs from the NegotiateChannels exchange.
8. Liveness: `Failed` if not connected for 20 s, counted from start and from each disconnect (checkConnectionTimeout pin:831-851, pin39:569-571). The app then discards the call (phoneCallDiscardReasonDisconnect: the symptom seen with outgoing calls today).

## 2. Signalling, byte for byte

### 2.1 Framing over phone.sendSignalingData (V1 = 7.0.0)
`data` of `phone.sendSignalingData` / `updatePhoneCallSignalingData` = exactly one packet:
```
wire      = msgKey[16] | AES-256-CTR(plaintext)               (same KDF/x as 2.7.7 SIGNALING)
plaintext = seq u32 BE | JSON bytes (UTF-8, no NUL, no length)
seq       = ++counter (starts at 1, NO flag bits)              (encryptRawPacket pin EncryptedConnection.cpp:101-117)
```
Receive (decryptRawPacket pin:119-155): size 21..128 KiB; derive key/iv from msgKey with x of the peer, decrypt, check msgKey = SHA256(K[88+x..+32] || plaintext)[8..24), replay check on `seq & 0x3FFFFFFF` (64-window registerIncomingCounter, same as 2.7.7), strip 4 bytes -> JSON. A gzip check (1F 8B) runs on every version (processSignalingMessage pin:1671-1683). V1 senders never compress, so treat gzip as "unsupported, log it".
No acks and no resends: MTProto delivers. The existing `c277_seal`/`c277_open` + replay window do all of this. New code: about 40 lines.

(8.0.0 for reference: `prepareForSendingRawMessage(msg, true)` = the 2.7.7 reliable-message machinery with the entry `seq | 0x7F | u32 len BE | JSON` (SerializeRawMessageWithSeq pin:72-85, kCustomId = 127). Acks/Empty as in CALL-277-SPEC.md sec. 3.)

### 2.2 JSON messages (Signaling.cpp pin; json11 prints object keys sorted)
Dispatch on `"@type"` (Message::parse pin:766-822). Unknown @type -> ignored.

**InitialSetup** (serialize pin:368-389, parse pin:391-449):
```json
{"@type":"InitialSetup","fingerprints":[{"fingerprint":"8F:...:2A","hash":"sha-256","setup":"active"}],
 "pwd":"<24 chars>","renomination":false,"ufrag":"<4 chars>"}
```
- `fingerprints` is REQUIRED (parse fails without it, pin:407-411); the peer uses only `[0]` (pin:1696-1700). `fingerprint` = RFC 4572 (uppercase hex, `:`-separated, of SHA-256 over our certificate's DER); `hash` = "sha-256".
- `setup`: the peer sends "actpass" if it is the caller, "passive" if it is the callee (pin:1577-1582). On receive (setRemoteParams pin:774-798): "active" -> the peer becomes DTLS SERVER; "passive" -> CLIENT; anything else -> caller is CLIENT, callee is SERVER. **We always send "active"** => the peer is always the DTLS server and we are always the DTLS client, in both call directions. Only a DTLS client is needed.
- `renomination`: send `false` so the controlling peer nominates with plain USE-CANDIDATE (no NOMINATION 0xC001 attribute). Unverified that webrtc M159 honours it exactly like m125.
- ufrag 4 / pwd 24 characters, as in 2.7.7 (pin NativeNetworkingImpl.cpp:507).

**Candidates** (pin:537-587):
```json
{"@type":"Candidates","candidates":[{"sdpString":"candidate:1 1 udp 33554431 reflector-2-3735928559.reflector 596 typ relay raddr 0.0.0.0 rport 0 generation 0 ufrag abcd network-id 1 network-cost 10"}]}
```
This is the same SDP line as 2.7.7 (c277_msg.c builds it). The peer parses it with JsepIceCandidate::Initialize (pin:1736-1745). Filtering by reflector id/port is the same as in 2.7.7 (ReflectorPort::CreateConnection pin39 ReflectorPort.cpp ~532-543).

**NegotiateChannels** (pin:451-507; MediaContent pin:227-372; PayloadType pin:133-225):
```json
{"@type":"NegotiateChannels","exchangeId":"1234567","contents":[
 {"type":"audio","ssrc":"987654321",
  "payloadTypes":[{"id":111,"name":"opus","clockrate":48000,"channels":2,
                   "feedbackTypes":[],"parameters":{"minptime":"10","useinbandfec":"1"}}],
  "rtpExtensions":[]}]}
```
- `exchangeId` and `ssrc` are decimal strings (uint32ToString pin:15-17); the parser also accepts numbers. `ssrcGroups` only for video.
- Semantics (ContentNegotiation.cpp): an OFFER lists the sender's own *send-only* contents (getPendingOffer pin:282-370). The ANSWER (same exchangeId) lists, as *recv-only*, the offerer's contents with the offerer's ssrc and the agreed codecs/extensions (getAnswer pin:395-574). The offerer's outgoing channel is created only from the answer (setAnswer pin:576-597, createNegotiatedChannels pin:1339-1375). The receiver's incoming channel is created from its own answer. => **We must (a) answer the peer's offer, or it never sends audio, and (b) send our own offer and get it answered, or the peer has no receive stream for our SSRC.**
- Race (pin:372-393): if both offers cross, the caller wins. Rule for us: as caller, send InitialSetup + offer at start; as callee, answer the caller's offer first, then send ours.
- Our answer: copy the peer's opus entry (keep its `id`, `parameters`), set `feedbackTypes:[]` and `rtpExtensions:[]` => the peer sends plain RTP without abs-send-time (id 2) / transport-cc (id 3) (ids from copyCodecsFromChannelManager pin:94-105). Our offer: PT 111 is safe, because the answer reuses the offer's PT numbers (webrtc CreateAnswer; unverified in M159 but standard). Answer only `audio` contents. A peer video offer (camera on) is left out of the answer, so the peer does not send video (setAnswer keeps only answered ssrcs).
- The peer's send codec ignores our fmtp. OutgoingAudioChannel forces `useinbandfec=1`, `ptime=60` (pin:159-163) and max 32 kbps (adjustBitratePreferences pin:2136-2139). **We cannot ask the peer for narrowband** (no maxplaybackrate path). This is the same situation as 2.7.7 (32 kbps WB/SWB packets, decoded at Fs = 8000).

**MediaState** (pin:589-750): `{"@type":"MediaState","muted":false,"lowBattery":false,"videoState":"inactive","videoRotation":0,"screencastState":"inactive"}`. In InstanceV2Impl it is sent **only over the SCTP data channel** (sendMediaState pin:1883-1913 returns while the channel is closed), never over phone.sendSignalingData. Parse it if it ever arrives on signalling (processSignalingData handles it from both paths).

### 2.3 Order we produce
Caller: InitialSetup -> offer -> Candidates (one message per ready reflector) -> answer when the peer's offer arrives.
Callee: queue everything until the key; on the peer's InitialSetup send ours; answer the peer's offer, then send ours; Candidates as reflectors become ready (the peer queues them until it has our InitialSetup).

## 3. Transport (NativeNetworkingImpl)

### 3.1 ICE + reflector: reuse call277 almost unchanged
- Same ReflectorRelayPortFactory/ReflectorPort, same "reflector" username/hex(peer_tag) creds, same id ranking (client-side, shared by all versions: tdesktop calls_call.cpp:79-90). c277_refl reuses as is.
- One difference: `network_reflector_resolve_remote_candidate_ip` defaults to **true** in v2 (pin:574 `getCustomParameterBoolDefaultTrue`); in 2.7.7 it is off. With it on, the peer's connection built from our signalled candidate is keyed by the resolved reflector IP, so its own pings already match. The prflx-twin trick is no longer required but does no harm (ReflectorPort pin39 ~549-562 guards against the collision). Keep originating checks in both roles exactly as c277_ice does.
- Field trial `skip_relay_to_non_relay_connections:true` (pin:935): irrelevant for us (relay only).
- STUN codec, FINGERPRINT, MI, roles, 500 ms / 2 s cadence: same as CALL-277-SPEC.md 2.3.
- Demux of the unwrapped reflector payload (RFC 7983): first byte 0..3 -> STUN (plus cookie check); 20..63 -> DTLS; 128..191 -> RTP/RTCP (SRTP); else drop. In 2.7.7 everything that was not STUN was EncryptedConnection; that branch goes away for 7.0.0.
- The `network_standalone_reflectors` mode (pin:856-920: hostnames `reflector-<id>-<role>.reflector`, roles 1/2, local candidates held back) appears only when the server sets it. Detect it and refuse (log). Unverified whether it is used.

### 3.2 DTLS (mandatory)
The peer refuses "connected" until `_dtlsSrtpTransport->IsWritable()` (pin:1027-1033). No DTLS = Failed after 20 s. It cannot be skipped unless the server sets `network_use_mtproto`.

What the peer's stack accepts (osa125:1020-1076; osaM159:1157-1212):
- Versions: m125 **DTLS 1.2 only**; M159 min DTLS 1.2, max DTLS 1.3 when the version is not given (osaM159:108-145). A client offering only 1.2 (no supported_versions extension) gets 1.2 in both.
- Cipher list `"DEFAULT:!NULL:!aNULL:!SHA256:!SHA384:!aECDH:!AESGCM+AES256:!aPSK:!3DES"` (same in both). Peer certificate = ECDSA P-256 (`KT_ECDSA`, pin:509) => usable suites: **TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256 (0xC02B)**, ECDHE_ECDSA_CHACHA20_POLY1305 (0xCCA9), ECDHE_ECDSA_AES_128_CBC_SHA (0xC009), AES_256_CBC_SHA (0xC00A). We offer C0 2B (+ C0 09 fallback).
- `SSL_VERIFY_PEER | SSL_VERIFY_FAIL_IF_NO_PEER_CERT` with a custom callback that only compares the digest with the signalled fingerprint (osa125:1040-1056). => **We must send a client certificate** (any self-signed X.509; ECDSA P-256 recommended) and CertificateVerify. Chain/validity are not checked (unverified for expiry: use notBefore = now-1 day, notAfter = now+30 days, as webrtc does).
- SRTP profiles offered by the peer (getDefaulCryptoOptions pin:482-487: AES_CM_128_HMAC_SHA1_80 + GCM 128/256). As client we offer only `use_srtp` profile **0x0001 SRTP_AES128_CM_HMAC_SHA1_80**, so the server has to pick it.
- HelloVerifyRequest: webrtc does not enable cookies; BoringSSL's DTLS server does not send HVR (from memory, **unverified**). Handle HVR anyway (cheap).
- Retransmission: the peer's BoringSSL resends its flight on its own timer (osa125:813-830). We ignore duplicates and resend our flight every 1 s (doubling up to 4 s) until we see the server's Finished.
- Not used by us: DTLS 1.3, post-quantum groups, DTLS-in-STUN (M159 field trials; only when both sides signal them; **unverified** that they are off by default in Telegram builds).

**Can BearSSL do DTLS?** No. Its engine is TLS-only: 5-byte record header, no epoch/sequence, no handshake fragment header, no cookie, no retransmission. RetroTLS (../retrotls) links BearSSL 0.6 primitives that we can reuse: `ec_p256_m31`, `ec_c25519_m31`, `ecdsa_i31` sign/verify (raw/asn1), `sha256`, HMAC, `br_tls12_sha256_prf`, `aes_ct`/`aes_small` + GCM, `x509_decoder` (to take the peer's SPKI out of its certificate). => **Hand-roll a DTLS 1.2 client record/handshake layer on top of BearSSL primitives.**

DTLS 1.2 client, exact bytes (RFC 6347 + RFC 5246 + RFC 5764):
- Record: `type u8 | FE FD | epoch u16 | seq u48 | len u16 | fragment`. Several records per datagram are possible (read until the end).
- Handshake: `msg_type u8 | len u24 | message_seq u16 | frag_off u24 | frag_len u24 | body`. The transcript hash covers each message with `frag_off = 0, frag_len = len` (reassembled). The first ClientHello and the HelloVerifyRequest are excluded when HVR is used.
- Flight 1 ClientHello (msg_seq 0; or 1 after HVR): `FE FD | random[32] | 00 (session id) | cookie len u8 + cookie | 00 04 C0 2B C0 09 | 01 00 | ext`. Extensions: `000a` supported_groups `00 04 00 1D 00 17` (X25519, P-256); `000b` ec_point_formats `01 00`; `000d` signature_algorithms `00 02 04 03` (ecdsa_secp256r1_sha256); `000e` use_srtp `00 02 00 01 00`; `0017` extended_master_secret (empty); `ff01` renegotiation_info `00`.
- Flight 2 (server, epoch 0): ServerHello(2) (check suite, use_srtp = 0001, EMS echoed or not) | Certificate(11) (SHA-256 of the leaf DER must equal the signalled fingerprint; take the P-256 key with br_x509_decoder) | ServerKeyExchange(12) `03 | group u16 | len u8 | point | 04 03 | len u16 | DER ECDSA sig` over `client_random || server_random || params` (verify) | CertificateRequest(13) | ServerHelloDone(14).
- Flight 3 (ours): Certificate(11) (our DER) | ClientKeyExchange(16) `len u8 | our ephemeral point` (32 B X25519 or 65 B P-256) | CertificateVerify(15) `04 03 | len | DER ECDSA(SHA-256(transcript))` | ChangeCipherSpec record (type 20, `01`, epoch 0) | Finished(20) in an **epoch-1** record: verify_data = PRF(ms, "client finished", SHA-256(transcript))[12].
- Keys: `ms` = PRF(pms, "extended master secret", session_hash)[48] when EMS is negotiated, else PRF(pms, "master secret", cr||sr). key_block = PRF(ms, "key expansion", sr||cr) -> client_key16 | server_key16 | client_iv4 | server_iv4. GCM record: nonce = iv4 || epoch u16 || seq u48 (explicit 8 bytes sent in clear); AAD = epoch||seq48||type||FE FD||plain_len; payload = explicit8 || ct || tag16.
- Flight 4 (server): ChangeCipherSpec + Finished (epoch 1, verify with "server finished"). Then the handshake is done. Ignore later epoch-1 application data (SCTP, sec. 3.4) and alerts (log them).
- SRTP keys (RFC 5764 4.2): PRF(ms, "EXTRACTOR-dtls_srtp", cr||sr)[60] = client_key16 | server_key16 | client_salt14 | server_salt14. We send with the client pair and receive with the server pair.

### 3.3 SRTP (AES_CM_128_HMAC_SHA1_80, RFC 3711)
- Session keys (kdr = 0): AES-CM PRF over master key/salt, labels 0 (k_e 16 B), 1 (k_a 20 B), 2 (k_s 14 B); SRTCP labels 3/4/5 only if we ever send RTCP.
- Protect: IV = (k_s<<16) XOR (SSRC<<64) XOR (index<<16), index = ROC<<16 | SEQ; AES-128-CTR over the payload; tag = HMAC-SHA1(k_a, header || ciphertext || ROC u32 BE)[0..10) appended.
- Unprotect: estimate ROC (RFC 3711 App. A), check the tag (constant time), 64-entry replay window, decrypt.
- RTCP (rtcp_mux, reduced size; pin:179-180): the peer sends SRTCP. **Drop it** (PT 200-206 after the first byte check). We send no RTCP. Webrtc audio plays from RTP alone (as in 2.7.7). Without transport-cc the peer has no feedback-driven BWE, its audio stays at the configured rate, and the "signal bars" (send_bandwidth_bps, writeStateLogRecords pin:1203-1238) are cosmetic only.

### 3.4 SCTP data channel: skip
`SctpDataChannelProviderInterfaceImpl` (pin, SctpDataChannelProviderInterfaceImpl.cpp:31-46,101-110) starts after "connected" over DTLS application data (ports 5000/5000; the caller is the DCEP opener). Its only use in InstanceV2Impl is MediaState (pin:1854-1913). A failed association calls onTerminated, which is a no-op (`//strong->restartDataChannel()`, pin NativeNetworkingImpl.cpp:713-715). => **We drop all SCTP.** Cost: the peer never sees our mute/low-battery, and we never see the peer's mute or camera state. The call itself is unaffected. A later minimal SCTP+DCEP (INIT/INIT-ACK/COOKIE, DATA/SACK, CRC32c, DCEP OPEN/ACK) is about 700 lines; optional.

## 4. Media

- RTP: V=2, no extensions (we negotiate none), PT = the negotiated opus id (111 in our offer; the peer's id when we answer), SSRC = the one we offered (random u32 != 0), timestamps on a **48 kHz clock**, seq random start. Opus payload exactly as in 2.7.7 (the c277_rtp packetiser is reused; only the PT/SSRC source changes). SSRCs are NOT fixed 1/2 like 2.7.7: take the peer's from its offer.
- The peer sends Opus mono (no `stereo=1`), FEC on, **60 ms packets**, up to 32 kbps (pin:159-163, 2136-2139), with AEC/NS (pin:132-145). Our decoder decodes at Fs = 8000. Same load as 2.7.7 today.
- Our send: keep the 2.7.7 encoder (8 kHz NB, 60 ms, FEC). Webrtc decodes any TOC.
- Minimum to keep the peer up: ICE answers to every request (connection writability) + DTLS done in time + any traffic. 20 s rule (sec. 1.8). No RTCP, SCTP or MediaState is needed. Exact M159 ICE "receiving"/writability timeouts: **unverified** (m125: about 2.5 s receive, 5 s/15 s write; c277_ice already lives with them).

## 5. Messages and work to produce (summary)

Produce: InitialSetup (1x), NegotiateChannels offer (1x) + answer (per peer offer), Candidates (per reflector), DTLS flights 1 and 3, SRTP RTP. Parse: InitialSetup, NegotiateChannels, Candidates, MediaState (rare), DTLS flights 2 and 4. Ignore: SRTCP, SCTP, unknown JSON @types, gzip.

## 6. N79 cost (369 MHz ARM11, GCCE 3.4 -O2, no asm)

| item | ops | estimate | basis |
|---|---|---|---|
| Our cert: P-256 keygen + self-sign | 2 base mults, once per install (cache key+DER in the data folder) | 40-150 ms once | **unverified**, scaled from BearSSL m31 cycle counts |
| ECDHE X25519 (keygen + shared) | 2 ladders | 20-80 ms | **unverified** |
| (or ECDHE P-256 if the server picks P-256) | 2 mults | 40-150 ms | **unverified** |
| ECDSA P-256 verify (ServerKeyExchange) | ~1.5 mults | 30-120 ms | **unverified** |
| ECDSA P-256 sign (CertificateVerify) | 1 base mult | 20-80 ms | **unverified** |
| SHA-256 transcript, PRF, GCM of 2 records, cert hash | ~10 KB hashed | < 5 ms | |
| **Handshake CPU total per call** | | **~100-350 ms** (still fine at 10x: 3.5 s of the 20 s budget) | prototype P2 measures it |
| SRTP per packet (~240 B in at 17 pps, ~100 B out at 17 pps) | ~15 AES-128 blocks + ~6 SHA-1 blocks | ~30-80 kcycles/pkt -> < 1 % CPU | replaces EncryptedConnection's 3x SHA-256 + AES-CTR: net zero |
| Opus 48k-content decode to 8 kHz | unchanged from 2.7.7 | 5.6-11.5 ms per 20 ms (measured, existing) | |
| RAM | DTLS state + reassembly 8-12 KB, certs 1 KB, SRTP 2 x 0.5 KB, JSON 4 KB buffers; BearSSL EC/ECDSA/GCM code ~40-60 KB | < 100 KB extra | |

The handshake blocks the helper's AO loop for its CPU time. Audio is not flowing yet at that point, but the 20 ms audio timer will be late: run the EC ops in one AO step each, or in a worker thread like RetroTLS (64 KB stack). BearSSL EC stack use: a few KB.

## 7. Reused vs new

Reused unchanged: c277_crypto (AES-256-CTR, SHA-256, SHA-1, HMAC-SHA1, CRC32, seal/open, replay), c277_refl, c277_stun, c277_ice, SDP candidate line (c277_msg.c), c277_rtp (packetiser, jitter buffer, 48 kHz clock), c277_agc, tgopus, the callaudio helper (VoIP audio services, routing, watchdog), Python call flow (request/accept/confirm, sendSignalingData, update handler, key handoff).
Reused from ../retrotls: BearSSL 0.6 source tree (EC, ECDSA, SHA-2, PRF, GCM/AES, x509_decoder), compiled into the helper (rtlscore.lib cannot be used: it carries the TLS engine and HTTP code).
New: V1 framing, JSON, negotiation, DTLS client, cert, SRTP, demux, version dispatch.

## 8. Work packages (C, GCC 3.4.3, C89-ish, AO, no threads unless noted)

| WP | Content | lines | days | risk |
|---|---|---|---|---|
| 1 | V1 signalling framing (raw seal/open + seq) on c277_crypto; 8.0.0 type-127 entry in c277_conn as an option | 60 (+60) | 0.5 | low |
| 2 | Minimal JSON tokenizer (jsmn-style) + emitter; InitialSetup/Candidates/NegotiateChannels/MediaState codec | 450 | 3 | low |
| 3 | v7 session: message ordering per role, offer/answer state (exchangeId, caller-wins), SSRC/PT selection, demux STUN/DTLS/SRTP, 20 s watchdog, logging | 450 | 4 | medium |
| 4 | DTLS 1.2 client: records (epochs, seq48), handshake header + reassembly, HVR, flights + retransmit timer, transcript, EMS/PRF, GCM records, Finished, exporter, alerts | 1,100 | 8 | **high** |
| 5 | X.509: self-signed ECDSA P-256 cert from a DER template (patch key, dates, signature), cache on disk; RFC 4572 fingerprint; peer leaf hash + SPKI via br_x509_decoder | 250 | 2 | medium |
| 6 | BearSSL integration into the helper's MMP (only the needed .c files), RNG seeding (RRandomSession as in RetroTLS), EC benchmark hook | 150 + build | 2 | medium (code size, GCCE quirks seen in RetroTLS already solved) |
| 7 | SRTP AES_CM_128_HMAC_SHA1_80 protect/unprotect, ROC, replay, key derivation; AES-128 key schedule | 300 | 2 | low (RFC 3711 B.2/B.3 test vectors) |
| 8 | RTP glue: negotiated PT/SSRC, SRTCP drop, no ext | 80 | 0.5 | low |
| 9 | Python: advertise and dispatch by `library_versions[0]` ("2.7.7" -> call277, "7.0.0" -> v7), log `custom_parameters` and refuse unknown framing flags, UI unchanged | 120 py | 1 | low |
| 10 | Host harness: RFC vectors; DTLS client vs `openssl s_server -dtls1_2 -use_srtp SRTP_AES128_CM_SHA1_80 -Verify 1` (ECDSA cert); self-loop of two v7 sessions needs a DTLS server -> use openssl as the peer instead; signalling/JSON golden files from a real call (P1) | 600 test | 4 | medium |
| 11 | Phone integration, tester calls both directions, tuning | - | 5 | medium |
| | **Total** | **~2,950 C + 120 py + 600 tests** | **~32 days: 5-7 weeks** | |

Optional later: SCTP + DCEP + MediaState (~700, 1 week); video over SRTP with the existing tgvideo/h264dec (needs a video content in the offer/answer; not estimated); 8.0.0 framing (+60 lines, WP1).

Strongest interop test without a Telegram account: tgcalls `tools/cli` registers the V2 variants already (CALL-277-SPEC.md sec. 6), so `--mode reflector --version 7.0.0` against our host build needs only the signalling bridge, not new engine registration. The Bazel build cost is the same as noted there.

## 9. Risks (ranked)

1. **Server custom parameters / version choice** (prob. medium, impact fatal): `network_kcp_experiment` (forces SCTP + gzip signalling for every version), `network_use_mtproto` (different media framing: cheaper for us, but a different code path), `network_standalone_reflectors`. The server's rule for picking a version from the two lists is unknown (CompatSignalingFraming.h says the server can even serve different versions to the two ends). De-risk: P1.
2. **Hand-rolled DTLS against BoringSSL** (prob. medium, impact high, fully testable offline): extension strictness (EMS, renegotiation_info, signature_algorithms), epoch/seq handling, fragmented server flights, retransmit timing, CertificateVerify hash choice. Mitigation: test against OpenSSL first, then the tgcalls CLI or a real peer; keep a pcap-like hex log of every DTLS datagram.
3. **7.0.0 disappearing** (prob. medium over months, impact high): tdesktop dropped InstanceImpl on 2026-12-03; 7.0.0 is the oldest V2 version. Mitigation: framing kept behind one interface; 8.0.0 is +60 lines; 12/13 (SCTP signalling) would be +1,000 lines.
4. N79 EC time (prob. low, impact medium): estimated 0.1-0.35 s, unmeasured. P2 measures it.
5. Cosmetic gaps: no mute/camera state either way (no SCTP), peer signal bars may be wrong.
6. Unverified libwebrtc M159 details (ICE timeouts, renomination flag, DTLS 1.3 / DTLS-in-STUN defaults in Telegram's builds; webrtc DTLS server never sending HVR).

## 10. Recommendation

**GO, conditionally.** 7.0.0 = the 2.7.7 stack (ICE/reflector/STUN/Opus/RTP all reused) + JSON signalling + a DTLS 1.2 client + SRTP. No SCTP, no gzip, no SDP, no RTCP, no video. Effort: ~2,950 lines of C, 5-7 weeks. It is the only path to current Desktop peers (and probably soon to all official clients).

Prototype first (1-2 days), before any WP:
- **P1 (day 1, decides go/no-go):** advertise `["7.0.0"]` (call with the tester, both directions). Check that acceptCall no longer gets 406 and log `phoneCall.custom_parameters` and `protocol.library_versions`. Decrypt the peer's signalling with the existing c277_open (x = 128 + peer's 0/8, strip the 4-byte seq) and log the plain JSON (InitialSetup, NegotiateChannels with the real opus id/fmtp, Candidates). Expected: JSON as in sec. 2.2, no gzip, none of the three custom flags. Any `network_kcp_experiment`/gzip/SCTP -> stop and re-plan (V3 signalling). The call will fail after 20 s; that is expected.
- **P2 (day 2):** tiny `tgecbench.exe` built with the BearSSL files from ../retrotls: time X25519 keygen+shared, P-256 ECDH, ECDSA sign and verify, 100x SHA-256/AES-128 blocks on the N79. Go if the handshake total is < 2 s.
- (Optional day 3) host DTLS ClientHello -> `openssl s_server -dtls1_2` to flush out record-layer bugs early.

NOT verified (could not or did not test):
- The server's version selection and custom_parameters for current calls; whether 7.0.0 is accepted for this tester (P1).
- iOS version lists; Android builds newer than the 545f5ae pin (whether they also dropped InstanceImpl).
- BoringSSL/webrtc M159 behaviour: HVR off, DTLS 1.3/PQ/DTLS-in-STUN off by default, EMS optional, X25519 preferred, renomination=false honoured, answer reusing the offer's PT, exact ICE timeouts.
- All N79 CPU numbers in sec. 6 except Opus (estimates only).
- That an SCTP-less peer never escalates (code read: onTerminated is a no-op at pin; not run).

## 11. Prototype results (2026-12-10, N79 RM-348, fw 10.045)

**P1 passed.** Calls between RetroTele 0.20.0 (advertising only `["7.0.0"]`) and Telegram Desktop 7.2.9 connected at the servers in both directions, with no 406. Server protocol `library_versions: ['7.0.0']`, `custom_parameters: None` (no `network_kcp_experiment`, no mtproto transport). Signalling decrypted with x = 128 (when the peer is the caller) or x = 136 (when we are), with one plain JSON per packet and no gzip: `InitialSetup` (ufrag, pwd, `renomination: true`, a sha-256 fingerprint with `setup: "actpass"`), `NegotiateChannels` (opus pt 111, 48000/2, minptime 10, useinbandfec 1, transport-cc, abs-send-time), and `Candidates` (reflector relay plus `phoneConnectionWebrtc` relay lines). When we were the caller, the callee sent only Candidates, so it probably waits for our InitialSetup.

**P2 passed** (native/ecbench, tgecbench.exe, BearSSL v0.6, CPU reported at 192 MHz):

| op | m31 / i31 | m15 / i15 |
|---|---|---|
| P-256 keygen + pub | 31.8 ms | 59.4 ms |
| P-256 ECDH | 43.2 ms | 69.4 ms |
| ECDSA P-256 sign | 36.2 ms | 62.2 ms |
| ECDSA P-256 verify | 78.8 ms | 128.7 ms |
| X25519 mul | 14.0 ms | 29.2 ms |
| TLS 1.2 PRF x4 | 0.8 ms | |
| SRTP 220 B: AES-CTR (ct) + HMAC-SHA1 | 0.15 + 0.04 ms | |

Handshake crypto with P-256 is about 190 ms (keygen, ECDH, sign CertificateVerify, verify ServerKeyExchange, PRF); with X25519 it's about 130 ms. Make the self-signed certificate at app start. SRTP costs about 0.2 ms per packet, under 1% CPU at 60 ms ptime in both directions. Use m31/i31. Verdict: **go**, far under the 2 s budget.
