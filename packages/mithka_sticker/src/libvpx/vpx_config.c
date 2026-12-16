/* Copyright (c) 2011 The WebM project authors. All Rights Reserved. */
/*  */
/* Use of this source code is governed by a BSD-style license */
/* that can be found in the LICENSE file in the root of the source */
/* tree. An additional intellectual property rights grant can be found */
/* in the file PATENTS.  All contributing project authors may */
/* be found in the AUTHORS file in the root of the source tree. */
#include "vpx/vpx_codec.h"
static const char* const cfg = "--target=generic-gnu --disable-examples --disable-unit-tests --disable-tools --disable-docs --disable-vp8-encoder --disable-vp9-encoder --disable-multithread --disable-webm-io --disable-libyuv --disable-vp9-highbitdepth --enable-size-limit --size-limit=1024x1024";
const char *vpx_codec_build_config(void) {return cfg;}
