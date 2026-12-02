// SPDX-License-Identifier: GPL-2.0-only
/*
 * Cryptographic API.
 *
 * LZ4KD compression algorithm for ZRAM (Universal GKI 5.10 ~ 6.12 LKM & Built-in)
 */

#include <linux/init.h>
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/crypto.h>
#include <linux/vmalloc.h>
#include <linux/string.h>
#include <crypto/internal/scompress.h>
#include "lz4kd.h"

#define LZ4KD_BASE_VERSION "2022.03.20"
#ifdef LZ4KD_COMMIT_COUNT
#define LZ4KD_MOD_VERSION LZ4KD_BASE_VERSION " (" LZ4KD_COMMIT_COUNT ")"
#else
#define LZ4KD_MOD_VERSION LZ4KD_BASE_VERSION
#endif

struct lz4kd_ctx {
	void *lz4kd_comp_mem;
};

static void *lz4kd_alloc_ctx(struct crypto_scomp *tfm)
{
	unsigned int state_size = lz4kd_encode_state_bytes_min();
	void *ctx;

	ctx = vmalloc(state_size);
	if (!ctx)
		return ERR_PTR(-ENOMEM);

	return ctx;
}

static void lz4kd_free_ctx(struct crypto_scomp *tfm, void *ctx)
{
	vfree(ctx);
}

static int lz4kd_init(struct crypto_tfm *tfm)
{
	struct lz4kd_ctx *ctx = crypto_tfm_ctx(tfm);
	unsigned int state_size = lz4kd_encode_state_bytes_min();

	ctx->lz4kd_comp_mem = vmalloc(state_size);
	if (!ctx->lz4kd_comp_mem)
		return -ENOMEM;

	return 0;
}

static void lz4kd_exit(struct crypto_tfm *tfm)
{
	struct lz4kd_ctx *ctx = crypto_tfm_ctx(tfm);

	vfree(ctx->lz4kd_comp_mem);
}

static int __lz4kd_compress_crypto(const u8 *src, unsigned int slen,
				   u8 *dst, unsigned int *dlen, void *ctx)
{
	int out_len;

	if (unlikely(!ctx))
		return -EINVAL;

	out_len = lz4kd_encode(ctx, src, dst, slen, *dlen, 0);
	if (out_len <= 0 || (unsigned int)out_len >= slen) {
		if (unlikely(*dlen < slen))
			return -EINVAL;
		memcpy(dst, src, slen);
		*dlen = slen;
		return 0;
	}

	*dlen = (unsigned int)out_len;
	return 0;
}

static int lz4kd_scompress(struct crypto_scomp *tfm, const u8 *src,
			   unsigned int slen, u8 *dst, unsigned int *dlen,
			   void *ctx)
{
	return __lz4kd_compress_crypto(src, slen, dst, dlen, ctx);
}

static int lz4kd_compress_crypto(struct crypto_tfm *tfm, const u8 *src,
				 unsigned int slen, u8 *dst, unsigned int *dlen)
{
	struct lz4kd_ctx *ctx = crypto_tfm_ctx(tfm);

	return __lz4kd_compress_crypto(src, slen, dst, dlen, ctx->lz4kd_comp_mem);
}

static int __lz4kd_decompress_crypto(const u8 *src, unsigned int slen,
				     u8 *dst, unsigned int *dlen, void *ctx)
{
	int out_len;

	out_len = lz4kd_decode(src, dst, slen, *dlen);
	if (out_len <= 0) {
		if (slen == *dlen) {
			memcpy(dst, src, slen);
			return 0;
		}
		return -EINVAL;
	}

	*dlen = (unsigned int)out_len;
	return 0;
}

static int lz4kd_sdecompress(struct crypto_scomp *tfm, const u8 *src,
			     unsigned int slen, u8 *dst, unsigned int *dlen,
			     void *ctx)
{
	return __lz4kd_decompress_crypto(src, slen, dst, dlen, NULL);
}

static int lz4kd_decompress_crypto(struct crypto_tfm *tfm, const u8 *src,
				   unsigned int slen, u8 *dst,
				   unsigned int *dlen)
{
	return __lz4kd_decompress_crypto(src, slen, dst, dlen, NULL);
}

static struct crypto_alg alg_lz4kd = {
	.cra_name		= "lz4kd",
	.cra_driver_name	= "lz4kd-generic",
	.cra_priority		= 300,
	.cra_flags		= CRYPTO_ALG_TYPE_COMPRESS,
	.cra_ctxsize		= sizeof(struct lz4kd_ctx),
	.cra_module		= THIS_MODULE,
	.cra_init		= lz4kd_init,
	.cra_exit		= lz4kd_exit,
	.cra_u			= {
		.compress = {
			.coa_compress    = lz4kd_compress_crypto,
			.coa_decompress  = lz4kd_decompress_crypto
		}
	}
};

static struct scomp_alg scomp = {
	.alloc_ctx		= lz4kd_alloc_ctx,
	.free_ctx		= lz4kd_free_ctx,
	.compress		= lz4kd_scompress,
	.decompress		= lz4kd_sdecompress,
	.base			= {
		.cra_name		= "lz4kd",
		.cra_driver_name	= "lz4kd-scomp",
		.cra_priority		= 300,
		.cra_module		= THIS_MODULE,
	}
};

static int __init lz4kd_mod_init(void)
{
	int ret;

	ret = crypto_register_alg(&alg_lz4kd);
	if (ret) {
		pr_err("lz4kd: [ERROR] Failed to register crypto_alg (err: %d)\n", ret);
		return ret;
	}

	ret = crypto_register_scomp(&scomp);
	if (ret) {
		pr_err("lz4kd: [ERROR] Failed to register scomp_alg (err: %d)\n", ret);
		crypto_unregister_alg(&alg_lz4kd);
		return ret;
	}

	pr_info("lz4kd: Loaded successfully (version: %s)\n", LZ4KD_MOD_VERSION);
	return 0;
}

static void __exit lz4kd_mod_fini(void)
{
	crypto_unregister_scomp(&scomp);
	crypto_unregister_alg(&alg_lz4kd);
	pr_info("lz4kd: Unloaded successfully\n");
}

module_init(lz4kd_mod_init);
module_exit(lz4kd_mod_fini);

MODULE_LICENSE("GPL");
MODULE_VERSION(LZ4KD_MOD_VERSION);
MODULE_DESCRIPTION("LZ4KD Compression Algorithm for ZRAM");
MODULE_ALIAS_CRYPTO("lz4kd");
