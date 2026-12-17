use crate::{Pixels, Result, Settings};

/// Pixels must already be sRGB: the encoder has nowhere to put a colour profile.
pub fn encode(pixels: &Pixels, s: &Settings) -> Result<Vec<u8>> {
    let quality = if s.lossless { 97.0 } else { s.quality as f32 };
    // Ten bits give smoother gradients, but macOS ignores transparency in 10-bit AVIFs.
    let depth = if pixels.has_alpha { ravif::BitDepth::Eight } else { ravif::BitDepth::Ten };
    let mut encoder =
        ravif::Encoder::new().with_quality(quality).with_alpha_quality((quality + 10.0).min(100.0)).with_speed(6).with_bit_depth(depth);
    if let Some(exif) = s.exif {
        encoder = encoder.with_exif(exif);
    }
    let image = ravif::Img::new(pixels.rgba.as_slice(), pixels.width, pixels.height);
    encoder.encode_rgba(image).map(|e| e.avif_file).map_err(|e| e.to_string())
}
