// tgecbench.exe: times the crypto a 7.0.0 call needs (docs/CALL-V7-SPEC.md, prototype P2):
// DTLS 1.2 client handshake = ECDHE (P-256 or X25519) + ECDSA P-256 sign (our cert) +
// ECDSA P-256 verify (peer's ServerKeyExchange) + SHA-256 PRF; then SRTP per packet
// (AES-128-CTR + HMAC-SHA1-80). BearSSL v0.6 from ../../../retrotls (bearssl.lib).
// Writes E:\retrotele_ecbench.txt (or C:\Data\...).
#include <e32base.h>
#include <f32file.h>
#include <hal.h>
#include <string.h>
#include <stdio.h>
#include "stdint.h"
#include "bearssl.h"

static RFile gF;
static TBool gOpen = EFalse;

static void Out(const char *s)
{
    if (gOpen) {
        TPtrC8 p((const TUint8 *)s, strlen(s));
        gF.Write(p);
        gF.Flush();
    }
}

static TInt64 NowUs()
{
    TTime t;
    t.UniversalTime();
    return t.Int64();
}

static br_hmac_drbg_context gRng;
static char gLine[200];

// Each test runs its body n times; reports ms per run.
#define BENCH(name, n, body) do { \
    TInt64 t0 = NowUs(); TInt i_; \
    for (i_ = 0; i_ < (n); i_++) { body; } \
    TInt64 dt = NowUs() - t0; \
    sprintf(gLine, "%-34s %8.2f ms  (%d runs)\r\n", name, (double)(dt) / 1000.0 / (n), (int)(n)); \
    Out(gLine); \
} while (0)

static void RunAll()
{
    static const unsigned char seed[33] = "retrotele ecbench fixed seed 123";
    br_hmac_drbg_init(&gRng, &br_sha256_vtable, seed, sizeof seed);
    const br_prng_class **rng = &gRng.vtable;

    unsigned char kbuf[BR_EC_KBUF_PRIV_MAX_SIZE], pbuf[BR_EC_KBUF_PUB_MAX_SIZE];
    unsigned char kbuf2[BR_EC_KBUF_PRIV_MAX_SIZE], pbuf2[BR_EC_KBUF_PUB_MAX_SIZE];
    br_ec_private_key sk, sk2;
    br_ec_public_key pk, pk2;
    unsigned char pt[80], sig[80], hash[32];
    size_t siglen = 0;
    const br_ec_impl *imps[2] = { &br_ec_p256_m31, &br_ec_p256_m15 };
    const char *names[2] = { "m31", "m15" };
    TInt k;

    TInt freq = 0;
    HAL::Get(HAL::ECPUSpeed, freq);
    sprintf(gLine, "tgecbench 1, CPU %d kHz\r\n", freq);
    Out(gLine);

    for (k = 0; k < 2; k++) {
        const br_ec_impl *ec = imps[k];
        char nm[64];
        br_ec_keygen(rng, ec, &sk, kbuf, BR_EC_secp256r1);
        br_ec_compute_pub(ec, &pk, pbuf, &sk);
        br_ec_keygen(rng, ec, &sk2, kbuf2, BR_EC_secp256r1);
        br_ec_compute_pub(ec, &pk2, pbuf2, &sk2);

        sprintf(nm, "P-256 keygen+pub (%s)", names[k]);
        BENCH(nm, 5, { br_ec_keygen(rng, ec, &sk2, kbuf2, BR_EC_secp256r1);
                       br_ec_compute_pub(ec, &pk2, pbuf2, &sk2); });
        sprintf(nm, "P-256 ECDH shared (%s)", names[k]);
        BENCH(nm, 5, { memcpy(pt, pk.q, pk.qlen); ec->mul(pt, pk.qlen, sk2.x, sk2.xlen, BR_EC_secp256r1); });

        memset(hash, 0x5a, 32);
        sprintf(nm, "ECDSA P-256 sign (%s, i31)", names[k]);
        BENCH(nm, 5, { siglen = br_ecdsa_i31_sign_asn1(ec, &br_sha256_vtable, hash, &sk, sig); });
        sprintf(nm, "ECDSA P-256 verify (%s, i31)", names[k]);
        TUint32 ok = 0;
        BENCH(nm, 5, { ok = br_ecdsa_i31_vrfy_asn1(ec, hash, 32, &pk, sig, siglen); });
        sprintf(gLine, "  verify result %lu\r\n", (unsigned long)ok);
        Out(gLine);
        sprintf(nm, "ECDSA P-256 sign (%s, i15)", names[k]);
        BENCH(nm, 5, { siglen = br_ecdsa_i15_sign_asn1(ec, &br_sha256_vtable, hash, &sk, sig); });
        sprintf(nm, "ECDSA P-256 verify (%s, i15)", names[k]);
        BENCH(nm, 5, { ok = br_ecdsa_i15_vrfy_asn1(ec, hash, 32, &pk, sig, siglen); });
    }

    {
        const br_ec_impl *ec = &br_ec_c25519_m31;
        unsigned char s[32], p[32];
        memset(s, 0x33, 32); s[0] &= 248; s[31] &= 127; s[31] |= 64;
        const unsigned char *g; size_t glen;
        g = ec->generator(BR_EC_curve25519, &glen);
        BENCH("X25519 mul (m31)", 5, { memcpy(p, g, 32); ec->mul(p, 32, s, 32, BR_EC_curve25519); });
        ec = &br_ec_c25519_m15;
        BENCH("X25519 mul (m15)", 5, { memcpy(p, g, 32); ec->mul(p, 32, s, 32, BR_EC_curve25519); });
    }

    {   // TLS 1.2 PRF (master secret + key block, ~ 4 PRF calls of <=128 bytes)
        unsigned char sec[48], out[128], seedb[64];
        br_tls_prf_seed_chunk ch;
        memset(sec, 1, 48); memset(seedb, 2, 64);
        ch.data = seedb; ch.len = 64;
        BENCH("TLS1.2 PRF SHA-256 x4", 10, {
            br_tls12_sha256_prf(out, 48, sec, 48, "master secret", 1, &ch);
            br_tls12_sha256_prf(out, 128, sec, 48, "key expansion", 1, &ch);
            br_tls12_sha256_prf(out, 12, sec, 48, "client finished", 1, &ch);
            br_tls12_sha256_prf(out, 12, sec, 48, "server finished", 1, &ch); });
    }

    {   // SRTP AES_CM_128_HMAC_SHA1_80, a 60 ms Opus packet ~ 200 bytes payload
        unsigned char key[16], iv[16], pkt[220], mac[20], ak[20];
        memset(key, 7, 16); memset(iv, 0, 16); memset(pkt, 9, sizeof pkt); memset(ak, 4, 20);
        br_aes_ct_ctr_keys ct; br_aes_small_ctr_keys sm;
        br_aes_ct_ctr_init(&ct, key, 16);
        br_aes_small_ctr_init(&sm, key, 16);
        br_hmac_key_context hk; br_hmac_context hc;
        br_hmac_key_init(&hk, &br_sha1_vtable, ak, 20);
        BENCH("SRTP 220B AES-CTR (ct)", 500, { br_aes_ct_ctr_run(&ct, iv, 0, pkt + 12, 208); });
        BENCH("SRTP 220B AES-CTR (small)", 500, { br_aes_small_ctr_run(&sm, iv, 0, pkt + 12, 208); });
        BENCH("SRTP 220B HMAC-SHA1", 500, { br_hmac_init(&hc, &hk, 10);
            br_hmac_update(&hc, pkt, 220); br_hmac_out(&hc, mac); });
    }
    Out("done\r\n");
}

static void MainL()
{
    RFs fs;
    User::LeaveIfError(fs.Connect());
    CleanupClosePushL(fs);
    if (gF.Replace(fs, _L("E:\\retrotele_ecbench.txt"), EFileWrite) == KErrNone ||
        gF.Replace(fs, _L("C:\\Data\\retrotele_ecbench.txt"), EFileWrite) == KErrNone)
        gOpen = ETrue;
    RunAll();
    if (gOpen) gF.Close();
    CleanupStack::PopAndDestroy(&fs);
}

GLDEF_C TInt E32Main()
{
    CTrapCleanup *tc = CTrapCleanup::New();
    TRAPD(err, MainL());
    delete tc;
    return err;
}
