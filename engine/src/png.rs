use crate::{Pixels, Result, Settings};
use std::borrow::Cow;
use std::time::Duration;

fn options(keep_metadata: bool) -> oxipng::Options {
    let mut o = oxipng::Options::from_preset(2);
    o.strip = if keep_metadata { oxipng::StripChunks::None } else { oxipng::StripChunks::Safe };
    o.optimize_alpha = true;
    o.force = true;
    o.timeout = Some(Duration::from_secs(30));
    o
}

pub fn squeeze(data: &[u8], keep_metadata: bool) -> Result<Vec<u8>> {
    oxipng::optimize_from_memory(data, &options(keep_metadata)).map_err(|e| e.to_string())
}

pub fn encode(pixels: &Pixels, s: &Settings) -> Result<Vec<u8>> {
    let raw = match (s.lossless, quantize(pixels, s.quality)) {
        (false, Some((palette, indexes))) => write_indexed(pixels, s, &palette, indexes)?,
        _ => write_full(pixels, s)?,
    };
    // Our own EXIF is the only metadata present, and it's here on purpose.
    squeeze(&raw, true)
}

/// Reduce to 256 colours, or `None` if that would be visibly worse than asked.
fn quantize(pixels: &Pixels, quality: u8) -> Option<(Vec<imagequant::RGBA>, Vec<u8>)> {
    let mut attr = imagequant::new();
    attr.set_speed(4).ok()?;
    attr.set_quality(quality.saturating_sub(25), quality).ok()?;
    let mut image = attr.new_image_borrowed(&pixels.rgba, pixels.width, pixels.height, 0.0).ok()?;
    let mut result = attr.quantize(&mut image).ok()?;
    result.set_dithering_level(0.9).ok()?;
    result.remapped(&mut image).ok()
}

fn info<'a>(pixels: &Pixels, s: &Settings<'a>) -> png::Info<'a> {
    let mut info = png::Info::with_size(pixels.width as u32, pixels.height as u32);
    info.bit_depth = png::BitDepth::Eight;
    info.icc_profile = s.icc.map(Cow::Borrowed);
    info.exif_metadata = s.exif.map(Cow::Borrowed);
    info
}

fn write(info: png::Info, data: &[u8]) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    let mut encoder = png::Encoder::with_info(&mut out, info).map_err(|e| e.to_string())?;
    encoder.set_compression(png::Compression::Fast); // oxipng does the real work
    let mut writer = encoder.write_header().map_err(|e| e.to_string())?;
    writer.write_image_data(data).map_err(|e| e.to_string())?;
    writer.finish().map_err(|e| e.to_string())?;
    Ok(out)
}

fn write_indexed(pixels: &Pixels, s: &Settings, palette: &[imagequant::RGBA], indexes: Vec<u8>) -> Result<Vec<u8>> {
    let mut info = info(pixels, s);
    info.color_type = png::ColorType::Indexed;
    info.palette = Some(palette.iter().flat_map(|c| [c.r, c.g, c.b]).collect::<Vec<u8>>().into());
    if palette.iter().any(|c| c.a < 255) {
        info.trns = Some(palette.iter().map(|c| c.a).collect::<Vec<u8>>().into());
    }
    write(info, &indexes)
}

fn write_full(pixels: &Pixels, s: &Settings) -> Result<Vec<u8>> {
    let mut info = info(pixels, s);
    if pixels.has_alpha {
        info.color_type = png::ColorType::Rgba;
        write(info, &pixels.rgba.iter().flat_map(|p| [p.r, p.g, p.b, p.a]).collect::<Vec<u8>>())
    } else {
        info.color_type = png::ColorType::Rgb;
        write(info, &pixels.rgba.iter().flat_map(|p| [p.r, p.g, p.b]).collect::<Vec<u8>>())
    }
}
