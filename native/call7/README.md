# native/call7: Telegram call library 7.0.0 pieces

Work package "DTLS client" (WP4 + WP5) from `docs/CALL-V7-SPEC.md` sec. 3.2 / 8.

## c7_dtls: DTLS 1.2 client

Portable C (GCC 3.4.3, C89 style), no malloc, no threads, no OS calls, no writable static
data. Crypto from BearSSL v0.6 in `../../../retrotls/third_party/bearssl` (ec_p256_m31,
ec_c25519_m31, ecdsa_i31, sha256, hmac_drbg, tls12 PRF, aes_ct + GCM, x509 decoder).

What it does (we are always the client, `setup: active`):
- ClientHello: suite `C02B` (ECDHE_ECDSA_AES_128_GCM_SHA256) only; groups x25519, secp256r1;
  ec_point_formats, signature_algorithms `0403`, use_srtp `0001` (AES128_CM_HMAC_SHA1_80),
  extended_master_secret, renegotiation_info.
- HelloVerifyRequest cookie, then ClientHello 2 (message_seq 1, transcript restarts).
- Records: epochs 0/1, 48-bit sequence numbers, several records per datagram, 64-entry
  anti-replay window on epoch 1, AES-128-GCM (nonce = iv4 | explicit epoch+seq).
- Handshake: fragment reassembly (8 messages / 8 KB ahead, byte bitmap), out-of-order
  fragments, duplicates; our flights are re-fragmented to the MTU (default 1200) on every send.
- Retransmission: 1 s doubling to 4 s, 10 tries per flight, plus an immediate resend
  (rate limited to 200 ms) when the server retransmits its previous flight.
- Server leaf certificate: SHA-256 must equal the signalled fingerprint (no chain check);
  its P-256 key verifies the ServerKeyExchange signature.
- Client certificate: self-signed ECDSA P-256 X.509 (`CN=WebRTC`, now-1 day .. now+30 days)
  built by `c7_cert_make`, sent when the server asks (webrtc always does), CertificateVerify
  signed with it. `cert.fingerprint` is the "AA:BB:..." string for our InitialSetup.
- Export: RFC 5705 `EXTRACTOR-dtls_srtp`, 60 bytes = client key16 | server key16 |
  client salt14 | server salt14. We send with the client half.

### API (c7_dtls.h)

```c
c7_cert cert;  c7_dtls *d = heap(sizeof *d);          /* ~24.5 KB, keep off the stack */
c7_cert_make(&cert, seed32, 32, unix_now);            /* at app start: ~70 ms on the N79 */
c7_dtls_init(d, &cert, peer_fingerprint, seed32b, 32, on_app, user);
c7_dtls_start(d, now_ms);
for (;;) {
    while ((n = c7_dtls_pop(d, buf, sizeof buf)) > 0) send_over_reflector(buf, n);
    /* demux: C7_IS_DTLS(first byte) */
    c7_dtls_input(d, pkt, len, now_ms);               /* on_app() gets decrypted app data */
    c7_dtls_tick(d, now_ms);                          /* after c7_dtls_timeout(d, now) ms */
    if (d->state == C7_ST_DONE) { c7_dtls_export_srtp(d, km60); break; }
    if (d->state == C7_ST_FAILED) log(c7_dtls_strerror(d->error), d->alert_rx);
}
n = c7_dtls_send(d, data, len, out, cap);             /* app data record (not needed: no SCTP) */
c7_dtls_close(d);                                     /* queues close_notify */
```

Every call returns the state (>= 0) or, once failed, the error (< 0). Seeds are 32+ random
bytes from the caller (RRandomSession on the phone); time is a wrap-safe ms counter.
Stack: BearSSL EC code needs a few KB; run it in a thread with a 16 KB+ stack.

## c7_srtp: SRTP AES_CM_128_HMAC_SHA1_80 (WP7)

RFC 3711 protect/unprotect for RTP; keys from `c7_dtls_export_srtp` (`c7_srtp_init_dtls`: we
send with the client half, receive with the server half). kdr 0 key derivation (labels 0/1/2),
sender ROC on sequence wrap, receiver ROC estimate (appendix A), constant-time 80-bit tag check,
64-packet replay window, CSRC/extension-aware header length. No SRTCP: the peer's RTCP is dropped
and we send none (spec 3.3). Tested against RFC 3711 B.2/B.3 vectors and libsrtp2 both ways
(sequence wrap, reordering, replays, tampering): `tests/test_srtp.c`.

## c7_json: 7.0.0 signalling JSON

jsmn-style tokenizer (no malloc, 256 tokens) plus builders/parsers for InitialSetup, Candidates,
NegotiateChannels (field rules of tgcalls v2/Signaling.cpp; keys emitted sorted like json11).

## c7_session: the 7.0.0 call (used by tgcallaudio.exe with `ver=700`)

Same shape as c277_session (datagrams in, output queue out, `now` in ms), reusing c277_refl /
c277_ice / c277_stun / c277_rtp / c277_crypto:
- V1 framing: `msgKey16 | AES-256-CTR(seq u32 BE | JSON)`, x_send = 128 + (out ? 0 : 8),
  x_recv = 128 + (out ? 8 : 0) (spec 2.1, confirmed in sec. 11), 64-entry replay window, gzip
  detected and refused.
- Order: caller sends InitialSetup + offer at once; callee sends InitialSetup only after the
  caller's, answers the caller's offer, then offers. Candidates (one reflector relay line,
  component 0 as tgcalls' "transport" channel) once the reflector answers HELLO.
- InitialSetup: our ufrag/pwd, our certificate fingerprint, `setup: active` (the peer becomes the
  DTLS server), `renomination` mirrors the peer when known (callee), false as caller.
- Offer: audio, opus 111 48000/2 minptime 10 useinbandfec 1, no extensions/feedback. Answer: the
  peer's audio contents with its opus id/params, no extensions/feedback (so plain RTP), video left
  out. Caller-wins race rule as ContentNegotiation.cpp.
- ICE connected + peer fingerprint known -> DTLS client starts; RFC 7983 demux (STUN 0-3,
  DTLS 20-63, RTP 128-191; RTCP dropped); DONE -> SRTP; Opus RTP (48 kHz clock, our random SSRC).
- Text log ring with a line per stage (signalling in/out with the JSON, ICE state, every DTLS
  datagram's records, DTLS state/alerts/timing, first SRTP packet in/out, auth failures).
`tests/test_session.c` runs it end to end, both call directions, against a simulated peer:
reflector, a second c277_ice, OpenSSL as a webrtc-shaped DTLS server (fingerprint checked against
our InitialSetup), libsrtp2 for the peer's media, plus lost ClientHello retransmission.
`tests/check_json.py` validates every JSON message we sent with Python's json module.

## Build and test

```sh
sh build.sh test      # PC: ASan/UBSan build, DTLS interop + fuzz, SRTP, session (needs openssl,
                      # libssl headers, libsrtp2)
sh build.sh symbian   # build/fp2/call7.lib, build/fp1/call7.lib (arm-none-symbianelf-gcc,
                      # retrotls flags), copied to epoc32/release/armv5/urel; tgcallaudio.mmp
                      # links call7.lib + bearssl.lib (native/build_native.sh runs this)
```

`tests/run_tests.py` runs `tests/dtls_peer` (UDP driver with loss/reorder options) against:
- `openssl s_server -dtls1_2 -use_srtp SRTP_AES128_CM_SHA1_80 -Verify 1 -keymatexport ...`
  (ECDSA P-256 cert): x25519, P-256, `-listen`, `-mtu 300` with loss + reordering, HVR with
  lost flights, wrong fingerprint (must fail). Note: s_server always does the cookie
  exchange, so all of these include a HelloVerifyRequest.
- `tests/dtls_server` (libssl, shaped like webrtc: no HVR, webrtc's cipher string, client
  cert required, accept-any verify): x25519, and P-256 + MTU 300 + loss/reorder. It also
  checks that our fingerprint string equals the server's SHA-256 of our certificate.

Each case checks the exported SRTP keys against the server's keying material and an
application-data exchange both ways. `tests/fuzz_dtls` replays a captured server flight
(the client is deterministic for a seed, so the replay completes offline), then 4000
mutated replays and 4000 garbage datagrams per capture, under ASan/UBSan.

## Status

Done: DTLS client + certificate, SRTP, JSON signalling, session; PC tests all pass (OpenSSL
3.6 DTLS interop, libsrtp2, end-to-end session both directions); Symbian compile (FP2 + FP1,
no .data/.bss); linked into tgcallaudio.exe (RetroTele 0.21.0, `ver=700`).

Not done / open:
- Not yet run against BoringSSL/webrtc (tgcalls) or on the phone (first test call pending).
- No SCTP data channel (spec 3.4): no mute/camera state either way.
- Symbian link needs `__aeabi_llsl`/`__aeabi_llsr` (64-bit shifts; bearssl.lib already
  needs `__aeabi_llsr`), resolved by the usual GCCE runtime libs.
- Not implemented on purpose: suites other than C02B (spec 3.2 mentions a C009 fallback),
  renegotiation, resumption, DTLS 1.3, SRTP GCM profiles, a second HelloVerifyRequest
  (fatal), close_notify-driven teardown beyond the state change.
