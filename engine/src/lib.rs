//! Prune's compression engine.
//!
//! The app decodes images with macOS and hands raw RGBA pixels (or original file
//! bytes, for lossless work) to this library through a small C interface.
//! Every entry point catches panics, so a bad image can never take the app down.

pub mod avif;
pub mod container;
pub mod jpeg;
pub mod png;
pub mod webp;

use std::ffi::CString;
use std::os::raw::c_char;
use std::panic::{catch_unwind, AssertUnwindSafe};

pub type Result<T> = std::result::Result<T, String>;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Format {
    Jpeg,
    Png,
    WebP,
    Avif,
}

impl Format {
    fn from_raw(raw: u32) -> Result<Self> {
        match raw {
            1 => Ok(Self::Jpeg),
            2 => Ok(Self::Png),
            3 => Ok(Self::WebP),
            4 => Ok(Self::Avif),
            _ => Err(format!("unknown output format {raw}")),
        }
    }
}

/// Straight-alpha, tightly packed RGBA pixels.
pub struct Pixels {
    pub rgba: Vec<rgb::RGBA8>,
    pub width: usize,
    pub height: usize,
    pub has_alpha: bool,
}

/// How to encode, plus what to carry along with the pixels.
pub struct Settings<'a> {
    /// 1–100, already mapped to the target codec's own scale.
    pub quality: u8,
    pub lossless: bool,
    pub icc: Option<&'a [u8]>,
    /// TIFF-structured EXIF block, without the `Exif\0\0` prefix.
    pub exif: Option<&'a [u8]>,
}

pub fn encode(format: Format, pixels: &Pixels, settings: &Settings) -> Result<Vec<u8>> {
    match format {
        Format::Jpeg => jpeg::encode(pixels, settings),
        Format::Png => png::encode(pixels, settings),
        Format::WebP => webp::encode(pixels, settings),
        Format::Avif => avif::encode(pixels, settings),
    }
}

/// Make a file smaller without changing a single pixel.
pub fn squeeze(format: Format, data: &[u8], keep_metadata: bool, orientation: u16) -> Result<Vec<u8>> {
    match format {
        Format::Jpeg => jpeg::squeeze(data, keep_metadata, orientation),
        Format::Png => png::squeeze(data, keep_metadata),
        Format::WebP => scrub(format, data, keep_metadata, orientation),
        Format::Avif => Err("AVIF files can't be repacked losslessly".into()),
    }
}

/// Copy a file, dropping private metadata but leaving image data untouched.
pub fn scrub(format: Format, data: &[u8], keep_metadata: bool, orientation: u16) -> Result<Vec<u8>> {
    if keep_metadata {
        return Ok(data.to_vec());
    }
    match format {
        Format::Jpeg => container::scrub_jpeg(data, orientation),
        Format::Png => container::scrub_png(data),
        Format::WebP => container::scrub_webp(data),
        Format::Avif => Err("AVIF metadata can't be removed without re-encoding".into()),
    }
}

// ---------------------------------------------------------------------------
// C interface. Mirrors app/Sources/CPrune/include/prune.h
// ---------------------------------------------------------------------------

#[repr(C)]
pub struct PruneResult {
    data: *mut u8,
    len: usize,
    /// Null on success, otherwise a UTF-8 message.
    error: *mut c_char,
}

#[repr(C)]
pub struct PruneImage {
    rgba: *const u8,
    width: usize,
    height: usize,
    stride: usize,
    has_alpha: bool,
    /// Core Graphics hands out premultiplied pixels; codecs want straight ones.
    premultiplied: bool,
}

#[repr(C)]
pub struct PruneSettings {
    format: u32,
    quality: u32,
    lossless: bool,
    icc: *const u8,
    icc_len: usize,
    /// A tiny JPEG whose EXIF block should be carried over.
    exif_carrier: *const u8,
    exif_carrier_len: usize,
}

fn finish(work: impl FnOnce() -> Result<Vec<u8>>) -> PruneResult {
    let outcome = catch_unwind(AssertUnwindSafe(work)).unwrap_or_else(|panic| {
        Err(panic
            .downcast_ref::<String>()
            .cloned()
            .or_else(|| panic.downcast_ref::<&str>().map(|s| s.to_string()))
            .unwrap_or_else(|| "the encoder gave up on this image".into()))
    });
    match outcome {
        Ok(bytes) => {
            let boxed = bytes.into_boxed_slice();
            let len = boxed.len();
            PruneResult { data: Box::into_raw(boxed) as *mut u8, len, error: std::ptr::null_mut() }
        }
        Err(message) => PruneResult {
            data: std::ptr::null_mut(),
            len: 0,
            error: CString::new(message.replace('\0', " ")).unwrap_or_default().into_raw(),
        },
    }
}

unsafe fn slice<'a>(ptr: *const u8, len: usize) -> Option<&'a [u8]> {
    if ptr.is_null() || len == 0 {
        None
    } else {
        Some(std::slice::from_raw_parts(ptr, len))
    }
}

unsafe fn gather(image: &PruneImage) -> Result<Pixels> {
    let (w, h) = (image.width, image.height);
    if image.rgba.is_null() || w == 0 || h == 0 || image.stride < w * 4 {
        return Err("the image has no pixels".into());
    }
    let mut rgba = Vec::with_capacity(w * h);
    for y in 0..h {
        let row = std::slice::from_raw_parts(image.rgba.add(y * image.stride), w * 4);
        rgba.extend(row.chunks_exact(4).map(|p| {
            let a = p[3];
            if !image.has_alpha {
                rgb::RGBA8::new(p[0], p[1], p[2], 255)
            } else if image.premultiplied && a != 255 {
                if a == 0 {
                    return rgb::RGBA8::new(0, 0, 0, 0);
                }
                let un = |c: u8| ((c as u32 * 255 + a as u32 / 2) / a as u32).min(255) as u8;
                rgb::RGBA8::new(un(p[0]), un(p[1]), un(p[2]), a)
            } else {
                rgb::RGBA8::new(p[0], p[1], p[2], a)
            }
        }));
    }
    Ok(Pixels { rgba, width: w, height: h, has_alpha: image.has_alpha })
}

/// # Safety
/// Pointers must describe valid memory for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn prune_encode(image: *const PruneImage, settings: *const PruneSettings) -> PruneResult {
    finish(|| {
        let (image, s) = match (image.as_ref(), settings.as_ref()) {
            (Some(i), Some(s)) => (i, s),
            _ => return Err("missing arguments".into()),
        };
        let pixels = gather(image)?;
        let exif = slice(s.exif_carrier, s.exif_carrier_len).and_then(container::jpeg_exif);
        encode(
            Format::from_raw(s.format)?,
            &pixels,
            &Settings {
                quality: s.quality.clamp(1, 100) as u8,
                lossless: s.lossless,
                icc: slice(s.icc, s.icc_len),
                exif: exif.as_deref(),
            },
        )
    })
}

/// # Safety
/// `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn prune_squeeze(data: *const u8, len: usize, format: u32, keep_metadata: bool, orientation: u16) -> PruneResult {
    finish(|| squeeze(Format::from_raw(format)?, slice(data, len).ok_or("the file is empty")?, keep_metadata, orientation))
}

/// # Safety
/// `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn prune_scrub(data: *const u8, len: usize, format: u32, keep_metadata: bool, orientation: u16) -> PruneResult {
    finish(|| scrub(Format::from_raw(format)?, slice(data, len).ok_or("the file is empty")?, keep_metadata, orientation))
}

/// Estimated quality (1–100) an existing JPEG was saved at, or 0 if unknown.
///
/// # Safety
/// `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn prune_jpeg_quality(data: *const u8, len: usize) -> u32 {
    catch_unwind(AssertUnwindSafe(|| slice(data, len).and_then(container::jpeg_quality).unwrap_or(0) as u32)).unwrap_or(0)
}

/// # Safety
/// `result` must come from this library and be freed only once.
#[no_mangle]
pub unsafe extern "C" fn prune_free(result: PruneResult) {
    if !result.data.is_null() {
        drop(Box::from_raw(std::ptr::slice_from_raw_parts_mut(result.data, result.len)));
    }
    if !result.error.is_null() {
        drop(CString::from_raw(result.error));
    }
}
