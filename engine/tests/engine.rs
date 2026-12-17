//! Every result is decoded with the independent `image` crate. AVIF is checked
//! by the Swift side, where macOS can decode it.

use image::GenericImageView;
use prune_engine::{container, encode, scrub, squeeze, Format, Pixels, Settings};

const ICC: &[u8] = b"pretend colour profile, long enough to notice when it goes missing";

fn plain(quality: u8) -> Settings<'static> {
    Settings { quality, lossless: false, icc: None, exif: None }
}

/// Smooth colour with texture, so it behaves like a photo.
fn photo(width: usize, height: usize, has_alpha: bool) -> Pixels {
    let mut seed = 7u32;
    let rgba = (0..width * height)
        .map(|i| {
            let (x, y) = ((i % width) as f32 / width as f32, (i / width) as f32 / height as f32);
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            let n = (seed >> 28) as f32;
            let v = |f: f32| (f * 220.0 + n).clamp(0.0, 255.0) as u8;
            rgb::RGBA8::new(v(x), v(y), v((x * 9.0).sin() * 0.5 + 0.5), if has_alpha && x < 0.5 { 0 } else { 255 })
        })
        .collect();
    Pixels { rgba, width, height, has_alpha }
}

fn mean_error(a: &Pixels, bytes: &[u8]) -> f64 {
    let b = image::load_from_memory(bytes).unwrap().to_rgba8();
    assert_eq!(b.dimensions(), (a.width as u32, a.height as u32));
    let total: f64 = a
        .rgba
        .iter()
        .zip(b.pixels())
        .filter(|(a, _)| a.a == 255)
        .map(|(a, b)| (a.r.abs_diff(b[0]) as f64 + a.g.abs_diff(b[1]) as f64 + a.b.abs_diff(b[2]) as f64) / 3.0)
        .sum();
    total / a.rgba.len() as f64
}

/// A TIFF block with a recognisable camera name in it.
fn exif() -> Vec<u8> {
    let mut t = b"II*\0\x08\0\0\0\x01\0\x0f\x01\x02\0\x0a\0\0\0\x1a\0\0\0\0\0\0\0".to_vec();
    t.extend(b"SECRETCAM\0");
    t
}

fn contains(haystack: &[u8], needle: &[u8]) -> bool {
    haystack.windows(needle.len()).any(|w| w == needle)
}

#[test]
fn every_format_decodes_close_to_the_original() {
    let p = photo(301, 203, false);
    for format in [Format::Jpeg, Format::Png, Format::WebP] {
        let out = encode(format, &p, &plain(80)).unwrap();
        let e = mean_error(&p, &out);
        assert!(e < 7.0, "{format:?} drifted by {e}");
        assert!(out.len() < p.rgba.len() * 4);
    }
}

#[test]
fn avif_is_an_avif() {
    let out = encode(Format::Avif, &photo(64, 64, true), &plain(60)).unwrap();
    assert_eq!(&out[4..12], b"ftypavif");
}

#[test]
fn lossless_png_and_webp_are_pixel_identical() {
    let p = photo(120, 90, false);
    for format in [Format::Png, Format::WebP] {
        let out = encode(format, &p, &Settings { lossless: true, ..plain(80) }).unwrap();
        assert_eq!(mean_error(&p, &out), 0.0, "{format:?}");
    }
}

#[test]
fn transparency_survives() {
    let p = photo(100, 80, true);
    for format in [Format::Png, Format::WebP] {
        let out = image::load_from_memory(&encode(format, &p, &plain(80)).unwrap()).unwrap();
        assert_eq!(out.get_pixel(5, 40)[3], 0, "{format:?}");
        assert_eq!(out.get_pixel(95, 40)[3], 255, "{format:?}");
    }
}

#[test]
fn transparent_becomes_white_in_jpeg() {
    let out = image::load_from_memory(&encode(Format::Jpeg, &photo(100, 80, true), &plain(80)).unwrap()).unwrap();
    assert!(out.get_pixel(5, 40).0[..3].iter().all(|&c| c > 245));
}

#[test]
fn gray_images_become_gray_jpegs() {
    let rgba = (0..64 * 64).map(|i| rgb::RGBA8::new((i % 256) as u8, (i % 256) as u8, (i % 256) as u8, 255)).collect();
    let out = encode(Format::Jpeg, &Pixels { rgba, width: 64, height: 64, has_alpha: false }, &plain(80)).unwrap();
    assert_eq!(image::load_from_memory(&out).unwrap().color().channel_count(), 1);
}

#[test]
fn one_pixel_images_work() {
    for format in [Format::Jpeg, Format::Png, Format::WebP, Format::Avif] {
        encode(format, &photo(1, 1, false), &plain(80)).unwrap_or_else(|e| panic!("{format:?}: {e}"));
    }
}

#[test]
fn squeezing_a_jpeg_changes_no_pixels() {
    let original = encode(Format::Jpeg, &photo(400, 300, false), &plain(90)).unwrap();
    // Rewrite as a plain baseline file, like a camera would produce.
    let pixels = image::load_from_memory(&original).unwrap();
    let mut camera = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut camera, 90).encode_image(&pixels).unwrap();
    let out = squeeze(Format::Jpeg, &camera, false, 1).unwrap();
    assert!(out.len() < camera.len(), "{} should beat {}", out.len(), camera.len());
    assert_eq!(image::load_from_memory(&out).unwrap().as_bytes(), image::load_from_memory(&camera).unwrap().as_bytes());
}

#[test]
fn private_info_goes_but_colour_and_rotation_stay() {
    let exif = exif();
    let dressed = Settings { icc: Some(ICC), exif: Some(&exif), ..plain(80) };
    for format in [Format::Jpeg, Format::Png, Format::WebP] {
        let file = encode(format, &photo(60, 40, true), &dressed).unwrap();
        image::load_from_memory(&file).unwrap();
        assert!(contains(&file, b"SECRETCAM"), "{format:?} should carry EXIF when asked");
        for out in [scrub(format, &file, false, 6).unwrap(), squeeze(format, &file, false, 6).unwrap()] {
            assert!(!contains(&out, b"SECRETCAM"), "{format:?} leaked EXIF");
            assert_eq!(mean_error(&photo(60, 40, true), &file), mean_error(&photo(60, 40, true), &out));
            if format == Format::Jpeg {
                assert!(contains(&out, ICC));
                // The rotation flag is the one bit of EXIF worth keeping.
                let t = container::jpeg_exif(&out).unwrap();
                assert_eq!(t[18], 6);
            }
            if format == Format::WebP {
                assert!(contains(&out, ICC));
            }
        }
        assert!(contains(&squeeze(format, &file, true, 1).unwrap(), b"SECRETCAM"), "{format:?} should keep EXIF when asked");
    }
}

#[test]
fn pictures_hidden_after_the_end_are_dropped() {
    let mut file = encode(Format::Jpeg, &photo(60, 40, false), &plain(80)).unwrap();
    file.extend(b"SECRETCAM trailing picture");
    assert!(!contains(&scrub(Format::Jpeg, &file, false, 1).unwrap(), b"SECRETCAM"));
}

#[test]
fn source_quality_is_estimated() {
    let p = photo(64, 64, false);
    for q in [35, 60, 75, 90] {
        let ours = container::jpeg_quality(&encode(Format::Jpeg, &p, &plain(q)).unwrap()).unwrap();
        assert!(ours.abs_diff(q) <= 2, "ours: asked {q}, got {ours}");
        let rgb: Vec<u8> = p.rgba.iter().flat_map(|c| [c.r, c.g, c.b]).collect();
        let mut theirs = Vec::new();
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut theirs, q).encode(&rgb, 64, 64, image::ExtendedColorType::Rgb8).unwrap();
        let got = container::jpeg_quality(&theirs).unwrap();
        assert!(got.abs_diff(q) <= 2, "theirs: asked {q}, got {got}");
    }
}

#[test]
fn damaged_files_are_errors_not_crashes() {
    for format in [Format::Jpeg, Format::Png, Format::WebP] {
        let good = encode(format, &photo(200, 200, false), &plain(80)).unwrap();
        assert!(squeeze(format, &good[..good.len() / 2], false, 1).is_err(), "{format:?} accepted half a file");
        assert!(squeeze(format, b"not an image at all", false, 1).is_err());
        assert!(squeeze(format, &[], false, 1).is_err());
        // Flip bytes all over: any answer is fine as long as we come back.
        for i in (0..good.len()).step_by(good.len() / 60 + 1) {
            let mut bad = good.clone();
            bad[i] ^= 0xA5;
            let _ = std::panic::catch_unwind(|| squeeze(format, &bad, false, 1));
        }
    }
}

#[test]
fn oversized_images_are_refused_politely() {
    let wide = Pixels { rgba: vec![rgb::RGBA8::new(1, 2, 3, 255); 17_000], width: 17_000, height: 1, has_alpha: false };
    assert!(encode(Format::WebP, &wide, &plain(80)).unwrap_err().contains("too large"));
}
