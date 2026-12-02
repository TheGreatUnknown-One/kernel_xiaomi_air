# SPDX-License-Identifier: GPL-2.0-only
obj-$(CONFIG_LZ4KD) += lz4kd.o

lz4kd-y := lz4kd_crypto.o \
           lz4kd_encode.o \
           lz4kd_encode_delta.o \
           lz4kd_decode.o \
           lz4kd_decode_delta.o

ccflags-y += -std=gnu11 -Wno-declaration-after-statement -O3 -I$(srctree)/$(src)
