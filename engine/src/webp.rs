use crate::{container, Pixels, Result, Settings};
use libwebp_sys::*;
use std::collections::HashSet;

pub fn encode(pixels: &Pixels, s: &Settings) -> Result<Vec<u8>> {
    if pixels.width > 16_383 || pixels.height > 16_383 {
        return Err("too large for WebP, which stops at 16,383 pixels a side".into());
    }
    let mut best = run(pixels, s.quality, s.lossless)?;
    // Screenshots and flat art are often smaller *and* perfect in lossless mode.
    if !s.lossless && looks_flat(pixels) {
        let exact = run(pixels, s.quality, true)?;
        if exact.len() <= best.len() {
            best = exact;
        }
    }
    container::dress_webp(&best, pixels.width, pixels.height, pixels.has_alpha, s.icc, s.exif)
}

fn looks_flat(pixels: &Pixels) -> bool {
    let step = (pixels.rgba.len() / 50_000).max(1);
    let mut seen = HashSet::new();
    for p in pixels.rgba.iter().step_by(step) {
        seen.insert((p.r, p.g, p.b, p.a));
        if seen.len() > 1024 {
            return false;
        }
    }
    true
}

struct Picture(WebPPicture, WebPMemoryWriter);

impl Drop for Picture {
    fn drop(&mut self) {
        unsafe {
            WebPPictureFree(&mut self.0);
            WebPMemoryWriterClear(&mut self.1);
        }
    }
}

fn run(pixels: &Pixels, quality: u8, lossless: bool) -> Result<Vec<u8>> {
    let oops = "WebP couldn't encode this image";
    let mut config = WebPConfig::new().map_err(|_| oops)?;
    config.thread_level = 1;
    if lossless {
        config.lossless = 1;
        config.quality = 75.0; // effort, not quality, in lossless mode
        config.method = 4;
    } else {
        config.quality = quality as f32;
        config.method = 5;
        config.use_sharp_yuv = 1;
        config.alpha_quality = 95;
    }
    unsafe {
        let mut p = Picture(WebPPicture::new().map_err(|_| oops)?, std::mem::zeroed());
        WebPMemoryWriterInit(&mut p.1);
        p.0.use_argb = 1;
        p.0.width = pixels.width as i32;
        p.0.height = pixels.height as i32;
        p.0.writer = Some(WebPMemoryWrite);
        p.0.custom_ptr = (&mut p.1 as *mut WebPMemoryWriter).cast();
        let import = if pixels.has_alpha { WebPPictureImportRGBA } else { WebPPictureImportRGBX };
        if import(&mut p.0, pixels.rgba.as_ptr().cast(), pixels.width as i32 * 4) == 0 || WebPEncode(&config, &mut p.0) == 0 {
            return Err(format!("{oops} ({:?})", p.0.error_code));
        }
        Ok(std::slice::from_raw_parts(p.1.mem, p.1.size).to_vec())
    }
}
