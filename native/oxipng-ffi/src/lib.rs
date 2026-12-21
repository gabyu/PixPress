//! C ABI over oxipng, used by Packages/PixCodecs (see pix_oxipng.h there).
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
