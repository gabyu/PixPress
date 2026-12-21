//! C ABI over the Rust parts of PixPress, used by Packages/PixCodecs (declared in pixcodecs.h):
//! oxipng (PNG), resize (Squoosh's resampling filters) and hqx (pixel-art upscaling).
//! Output buffers are allocated with the C allocator so callers free them with free().

use std::os::raw::{c_int, c_void};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use oxipng::{BitDepth, ColorType, Options, RawImage};

extern "C" {
    fn malloc(size: usize) -> *mut c_void;
}

/// Copy `bytes` into a malloc'd buffer and hand it to the caller.
unsafe fn hand_out(bytes: Vec<u8>, out: *mut *mut u8, out_len: *mut usize) -> c_int {
    let ptr = malloc(bytes.len().max(1)) as *mut u8;
    if ptr.is_null() {
        return -2;
    }
    std::ptr::copy_nonoverlapping(bytes.as_ptr(), ptr, bytes.len());
    *out = ptr;
    *out_len = bytes.len();
    0
}

fn options(level: u8, interlace: bool) -> Options {
    let mut opts = Options::from_preset(level.min(6));
    opts.interlace = Some(interlace);
    opts
}

/// Encode 8-bit RGBA pixels as an optimized PNG (what Squoosh's OxiPNG encoder does).
/// Returns 0 on success; on success `*out` must be released with free().
#[no_mangle]
pub unsafe extern "C" fn pix_oxipng_encode_rgba(
    rgba: *const u8,
    width: u32,
    height: u32,
    level: u8,
    interlace: bool,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> c_int {
    if rgba.is_null() || out.is_null() || out_len.is_null() || width == 0 || height == 0 {
        return -1;
    }
    let len = width as usize * height as usize * 4;
    let data = slice::from_raw_parts(rgba, len).to_vec();
    let result = catch_unwind(AssertUnwindSafe(|| {
        let raw = RawImage::new(width, height, ColorType::RGBA, BitDepth::Eight, data).ok()?;
        raw.create_optimized_png(&options(level, interlace)).ok()
    }));
    match result {
        Ok(Some(png)) => hand_out(png, out, out_len),
        _ => -3,
    }
}

/// Losslessly re-optimize an existing PNG file.
#[no_mangle]
pub unsafe extern "C" fn pix_oxipng_optimize_png(
    png: *const u8,
    png_len: usize,
    level: u8,
    interlace: bool,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> c_int {
    if png.is_null() || out.is_null() || out_len.is_null() {
        return -1;
    }
    let data = slice::from_raw_parts(png, png_len);
    let result = catch_unwind(AssertUnwindSafe(|| {
        oxipng::optimize_from_memory(data, &options(level, interlace)).ok()
    }));
    match result {
        Ok(Some(bytes)) => hand_out(bytes, out, out_len),
        _ => -3,
    }
}

// ------------------------------------------------------------------ resize

fn srgb_to_linear(v: u8) -> f32 {
    let c = v as f32 / 255.0;
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

fn linear_to_srgb(v: f32) -> f32 {
    if v <= 0.003_130_8 { v * 12.92 } else { 1.055 * v.powf(1.0 / 2.4) - 0.055 }
}

/// Resample RGBA8 with Squoosh's filters. method: 0 triangle, 1 Catmull-Rom, 2 Mitchell, 3 Lanczos3.
/// `premultiply` resamples premultiplied colour; `linear` resamples in linear light.
/// Mirrors codecs/resize/src/lib.rs in Squoosh. `dst` must hold dst_w * dst_h * 4 bytes.
#[no_mangle]
pub unsafe extern "C" fn pix_resize_rgba(
    src: *const u8,
    src_w: u32,
    src_h: u32,
    dst: *mut u8,
    dst_w: u32,
    dst_h: u32,
    method: u32,
    premultiply: bool,
    linear: bool,
) -> c_int {
    use resize::{Pixel, Type};
    use rgb::FromSlice;

    if src.is_null() || dst.is_null() || src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 {
        return -1;
    }
    let typ = match method {
        0 => Type::Triangle,
        1 => Type::Catrom,
        2 => Type::Mitchell,
        _ => Type::Lanczos3,
    };
    let (sw, sh, dw, dh) = (src_w as usize, src_h as usize, dst_w as usize, dst_h as usize);
    let input = slice::from_raw_parts(src, sw * sh * 4);
    let output = slice::from_raw_parts_mut(dst, dw * dh * 4);

    let result = catch_unwind(AssertUnwindSafe(|| -> Option<()> {
        if !premultiply && !linear {
            let mut resizer = resize::new(sw, sh, dw, dh, Pixel::RGBA8, typ).ok()?;
            resizer.resize(input.as_rgba(), output.as_rgba_mut()).ok()?;
            return Some(());
        }
        let mut pre = vec![0f32; sw * sh * 4];
        for i in 0..sw * sh {
            let a = input[4 * i + 3] as f32 / 255.0;
            for j in 0..3 {
                let v = input[4 * i + j];
                let c = if linear { srgb_to_linear(v) } else { v as f32 / 255.0 };
                pre[4 * i + j] = if premultiply { c * a } else { c };
            }
            pre[4 * i + 3] = a;
        }
        let mut out = vec![0f32; dw * dh * 4];
        let mut resizer = resize::new(sw, sh, dw, dh, Pixel::RGBAF32, typ).ok()?;
        resizer.resize(pre.as_rgba(), out.as_rgba_mut()).ok()?;
        for i in 0..dw * dh {
            let a = out[4 * i + 3].clamp(0.0, 1.0);
            for j in 0..3 {
                let mut c = out[4 * i + j];
                if premultiply {
                    c = if a > 0.0 { c / a } else { 0.0 };
                }
                let c = if linear { linear_to_srgb(c.clamp(0.0, 1.0)) } else { c };
                output[4 * i + j] = (c * 255.0).round().clamp(0.0, 255.0) as u8;
            }
            output[4 * i + 3] = (a * 255.0).round() as u8;
        }
        Some(())
    }));
    match result {
        Ok(Some(())) => 0,
        _ => -3,
    }
}

// ------------------------------------------------------------------ hqx

/// hq2x/hq3x/hq4x pixel-art upscaling (Squoosh's "hqx" resize method).
/// `dst` must hold (src_w * factor) * (src_h * factor) * 4 bytes.
#[no_mangle]
pub unsafe extern "C" fn pix_hqx_rgba(src: *const u8, src_w: u32, src_h: u32, factor: u32, dst: *mut u8) -> c_int {
    if src.is_null() || dst.is_null() || src_w == 0 || src_h == 0 || !(2..=4).contains(&factor) {
        return -1;
    }
    let (w, h, f) = (src_w as usize, src_h as usize, factor as usize);
    let bytes = slice::from_raw_parts(src, w * h * 4);
    // Same packing as Squoosh: the RGBA bytes read as little-endian u32s.
    let input: Vec<u32> = bytes.chunks_exact(4).map(|p| u32::from_le_bytes([p[0], p[1], p[2], p[3]])).collect();
    let result = catch_unwind(AssertUnwindSafe(|| {
        let mut output = vec![0u32; w * h * f * f];
        match f {
            2 => hqx::hq2x(&input, &mut output, w, h),
            3 => hqx::hq3x(&input, &mut output, w, h),
            _ => hqx::hq4x(&input, &mut output, w, h),
        }
        output
    }));
    match result {
        Ok(output) => {
            let out = slice::from_raw_parts_mut(dst, output.len() * 4);
            for (i, px) in output.iter().enumerate() {
                out[4 * i..4 * i + 4].copy_from_slice(&px.to_le_bytes());
            }
            0
        }
        Err(_) => -3,
    }
}
