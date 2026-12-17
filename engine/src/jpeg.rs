use crate::{container, Pixels, Result, Settings};
use mozjpeg_sys as ffi;
use std::mem;

pub fn encode(pixels: &Pixels, s: &Settings) -> Result<Vec<u8>> {
    if pixels.width > 65_500 || pixels.height > 65_500 {
        return Err("too large for JPEG, which stops at 65,500 pixels a side".into());
    }
    // "Lossless" JPEG from raw pixels doesn't exist, so get as close as is sensible.
    let quality = if s.lossless { 95 } else { s.quality };
    let gray = pixels.rgba.iter().all(|p| p.r == p.g && p.g == p.b);

    let mut c = mozjpeg::Compress::new(mozjpeg::ColorSpace::JCS_RGB);
    c.set_size(pixels.width, pixels.height);
    if gray {
        c.set_color_space(mozjpeg::ColorSpace::JCS_GRAYSCALE);
    }
    c.set_quality(quality as f32);
    c.set_progressive_mode();
    c.set_optimize_coding(true);
    if !gray {
        // Fine coloured detail survives at high quality, saves bytes below it.
        let px = if quality >= 88 { (1, 1) } else { (2, 2) };
        c.set_chroma_sampling_pixel_sizes(px, px);
    }

    let fail = |e: std::io::Error| e.to_string();
    let mut out = c.start_compress(Vec::new()).map_err(fail)?;
    if let Some(exif) = s.exif.filter(|e| e.len() < 65_000) {
        out.write_marker(mozjpeg::Marker::APP(1), &[b"Exif\0\0", exif].concat());
    }
    if let Some(icc) = s.icc {
        out.write_icc_profile(icc);
    }
    let mut row = Vec::with_capacity(pixels.width * 3);
    for line in pixels.rgba.chunks_exact(pixels.width) {
        row.clear();
        // JPEG has no transparency: settle see-through pixels onto white.
        row.extend(line.iter().flat_map(|p| {
            let over = |c: u8| ((c as u32 * p.a as u32 + 255 * (255 - p.a as u32) + 127) / 255) as u8;
            [over(p.r), over(p.g), over(p.b)]
        }));
        out.write_scanlines(&row).map_err(fail)?;
    }
    out.finish().map_err(fail)
}

/// libjpeg state that cleans up after itself, even when libjpeg bails out.
struct Transcoder {
    src: ffi::jpeg_decompress_struct,
    dst: ffi::jpeg_compress_struct,
    err: ffi::jpeg_error_mgr,
    out: *mut u8,
    out_len: libc::c_ulong,
}

impl Drop for Transcoder {
    fn drop(&mut self) {
        unsafe {
            ffi::jpeg_destroy_compress(&mut self.dst);
            ffi::jpeg_destroy_decompress(&mut self.src);
            libc::free(self.out.cast());
        }
    }
}

extern "C-unwind" fn bail(_: &mut ffi::jpeg_common_struct) {
    std::panic::resume_unwind(Box::new("this JPEG is damaged".to_string()));
}

extern "C-unwind" fn hush(info: &mut ffi::jpeg_common_struct, level: libc::c_int) {
    if level < 0 {
        unsafe { (*info.err).num_warnings += 1 };
    }
}

/// Repack a JPEG's existing coefficients with better entropy coding.
pub fn squeeze(data: &[u8], keep_metadata: bool, orientation: u16) -> Result<Vec<u8>> {
    let metadata = container::jpeg_metadata(data, keep_metadata, orientation)?;
    let repacked = unsafe {
        // Boxed because libjpeg keeps pointers into these structs.
        let mut t: Box<Transcoder> = Box::new(mem::zeroed());
        let t = &mut *t;
        ffi::jpeg_std_error(&mut t.err);
        t.err.error_exit = Some(bail);
        t.err.emit_message = Some(hush);
        t.src.common.err = &mut t.err;
        t.dst.common.err = &mut t.err;
        ffi::jpeg_create_decompress(&mut t.src);
        ffi::jpeg_create_compress(&mut t.dst);

        ffi::jpeg_mem_src(&mut t.src, data.as_ptr(), data.len() as _);
        ffi::jpeg_read_header(&mut t.src, 1);
        let coefficients = ffi::jpeg_read_coefficients(&mut t.src);
        ffi::jpeg_copy_critical_parameters(&t.src, &mut t.dst);
        t.dst.optimize_coding = 1;
        ffi::jpeg_simple_progression(&mut t.dst);
        ffi::jpeg_mem_dest(&mut t.dst, &mut t.out, &mut t.out_len);
        ffi::jpeg_write_coefficients(&mut t.dst, coefficients);
        ffi::jpeg_finish_compress(&mut t.dst);
        ffi::jpeg_finish_decompress(&mut t.src);
        if t.err.num_warnings > 0 {
            return Err("this JPEG is damaged".into());
        }
        std::slice::from_raw_parts(t.out, t.out_len as usize).to_vec()
    };
    container::splice_jpeg(&repacked, &metadata)
}
