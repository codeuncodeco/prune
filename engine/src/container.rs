//! Just enough JPEG, PNG and WebP container parsing to move metadata around
//! without touching image data.

use crate::Result;

const EXIF: &[u8] = b"Exif\0\0";
const ICC: &[u8] = b"ICC_PROFILE\0";

// ---------------------------------------------------------------- JPEG

/// One marker segment. `raw` covers the marker, the header and, for scans,
/// the entropy-coded data after it.
pub struct Segment<'a> {
    pub marker: u8,
    pub payload: &'a [u8],
    raw: &'a [u8],
}

/// Split a JPEG into segments, from after SOI up to (not including) EOI.
/// Anything after EOI, such as embedded extra pictures, is ignored.
pub fn jpeg_segments(data: &[u8]) -> Result<Vec<Segment<'_>>> {
    let broken = || "this JPEG is damaged".to_string();
    if data.len() < 4 || data[..2] != [0xFF, 0xD8] {
        return Err("this isn't a JPEG".into());
    }
    let mut segments = Vec::new();
    let mut at = 2;
    loop {
        while *data.get(at).ok_or_else(broken)? != 0xFF {
            at += 1; // tolerate stray bytes between segments, as decoders do
        }
        let start = at;
        while *data.get(at).ok_or_else(broken)? == 0xFF {
            at += 1;
        }
        let marker = data[at];
        at += 1;
        match marker {
            0xD9 => return Ok(segments),
            0x00 | 0x01 | 0xD0..=0xD7 => continue,
            _ => {}
        }
        let len = u16::from_be_bytes([*data.get(at).ok_or_else(broken)?, *data.get(at + 1).ok_or_else(broken)?]) as usize;
        let payload = data.get(at + 2..at + len.max(2)).ok_or_else(broken)?;
        at += len.max(2);
        if marker == 0xDA {
            loop {
                match (data.get(at), data.get(at + 1)) {
                    (Some(0xFF), Some(0x00 | 0xD0..=0xD7)) => at += 2,
                    (Some(0xFF), Some(0xFF)) => at += 1,
                    (Some(0xFF), Some(_)) => break,
                    (Some(_), Some(_)) => at += 1,
                    _ => return Err(broken()),
                }
            }
        }
        segments.push(Segment { marker, payload, raw: &data[start..at] });
    }
}

/// The TIFF block inside a JPEG's EXIF segment.
pub fn jpeg_exif(data: &[u8]) -> Option<Vec<u8>> {
    jpeg_segments(data)
        .ok()?
        .iter()
        .find(|s| s.marker == 0xE1 && s.payload.starts_with(EXIF))
        .map(|s| s.payload[EXIF.len()..].to_vec())
}

fn segment_bytes(marker: u8, payload: &[u8]) -> Vec<u8> {
    let mut out = vec![0xFF, marker];
    out.extend(((payload.len() + 2) as u16).to_be_bytes());
    out.extend(payload);
    out
}

/// An EXIF segment holding nothing but the rotation flag.
fn orientation_segment(orientation: u16) -> Vec<u8> {
    let mut payload = EXIF.to_vec();
    payload.extend(b"II*\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0");
    payload.extend(orientation.to_le_bytes());
    payload.extend([0; 6]);
    segment_bytes(0xE1, &payload)
}

/// Metadata segments from `data` that should survive, ready to splice in.
pub fn jpeg_metadata(data: &[u8], keep_all: bool, orientation: u16) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    if !keep_all && (2..=8).contains(&orientation) {
        out.extend(orientation_segment(orientation));
    }
    for s in jpeg_segments(data)? {
        let is_icc = s.marker == 0xE2 && s.payload.starts_with(ICC);
        // Multi-picture offsets point at trailing data that we never carry over.
        let is_mpf = s.marker == 0xE2 && s.payload.starts_with(b"MPF\0");
        let is_meta = matches!(s.marker, 0xE1..=0xED | 0xEF | 0xFE);
        if is_icc || (keep_all && is_meta && !is_mpf) {
            out.extend(s.raw);
        }
    }
    Ok(out)
}

/// Insert segments right after SOI and any JFIF header.
pub fn splice_jpeg(jpeg: &[u8], extra: &[u8]) -> Result<Vec<u8>> {
    let jfif = jpeg_segments(jpeg)?.first().filter(|s| s.marker == 0xE0).map_or(0, |s| s.raw.len());
    let at = 2 + jfif;
    let mut out = Vec::with_capacity(jpeg.len() + extra.len());
    out.extend(&jpeg[..at]);
    out.extend(extra);
    out.extend(&jpeg[at..]);
    Ok(out)
}

pub fn scrub_jpeg(data: &[u8], orientation: u16) -> Result<Vec<u8>> {
    let metadata = jpeg_metadata(data, false, orientation)?;
    let mut out = vec![0xFF, 0xD8];
    let segments = jpeg_segments(data)?;
    // JFIF and Adobe headers change how colours decode, so they always stay.
    let keeps = |s: &&Segment| !matches!(s.marker, 0xE1..=0xED | 0xEF | 0xFE);
    let (jfif, rest): (Vec<_>, Vec<_>) = segments.iter().filter(keeps).partition(|s| s.marker == 0xE0);
    jfif.iter().take(1).for_each(|s| out.extend(s.raw));
    out.extend(metadata);
    rest.iter().for_each(|s| out.extend(s.raw));
    out.extend([0xFF, 0xD9]);
    Ok(out)
}

/// Annex K luminance table (most encoders) and the one mozjpeg uses.
const LUMA_TABLES: [[u16; 64]; 2] = [
    [
        16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62, 18,
        22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103,
        99,
    ],
    [
        16, 16, 16, 18, 25, 37, 56, 85, 16, 17, 20, 27, 34, 40, 53, 75, 16, 20, 24, 31, 43, 62, 91, 135, 18, 27, 31, 40, 53, 74, 106, 156,
        25, 34, 43, 53, 69, 94, 131, 189, 37, 40, 62, 74, 94, 124, 169, 238, 56, 53, 91, 106, 131, 169, 226, 311, 85, 75, 135, 156, 189,
        238, 311, 418,
    ],
];

const ZIGZAG: [usize; 64] = [
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28, 35, 42, 49, 56, 57,
    50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];

/// Work out roughly what quality a JPEG was saved at from its luma table.
pub fn jpeg_quality(data: &[u8]) -> Option<u8> {
    let segments = jpeg_segments(data).ok()?;
    let mut table = None;
    for s in segments.iter().filter(|s| s.marker == 0xDB) {
        let mut p = s.payload;
        while let Some((&head, rest)) = p.split_first() {
            let size = if head >> 4 == 0 { 64 } else { 128 };
            let body = rest.get(..size)?;
            if head & 15 == 0 && table.is_none() {
                let mut t = [0u16; 64];
                for (i, &natural) in ZIGZAG.iter().enumerate() {
                    t[natural] = if size == 64 { body[i] as u16 } else { u16::from_be_bytes([body[2 * i], body[2 * i + 1]]) };
                }
                table = Some(t);
            }
            p = &rest[size..];
        }
    }
    let table = table?;
    LUMA_TABLES
        .iter()
        .map(|base| {
            // Entries clamped to 1 or 255 say nothing about the scale.
            let ratios: Vec<f64> =
                table.iter().zip(base).filter(|(&q, _)| q > 1 && q < 255).map(|(&q, &b)| q as f64 * 100.0 / b as f64).collect();
            if ratios.len() < 8 {
                return (if table[0] <= 1 { 0.0 } else { f64::MAX }, 99.0);
            }
            let mean = ratios.iter().sum::<f64>() / ratios.len() as f64;
            let spread = ratios.iter().map(|r| (r - mean).powi(2)).sum::<f64>() / ratios.len() as f64 / (mean * mean);
            (spread, if mean <= 100.0 { (200.0 - mean) / 2.0 } else { 5000.0 / mean })
        })
        .min_by(|a, b| a.0.total_cmp(&b.0))
        .map(|(_, q)| q.round().clamp(1.0, 100.0) as u8)
}

// ---------------------------------------------------------------- PNG

pub fn scrub_png(data: &[u8]) -> Result<Vec<u8>> {
    const PRIVATE: [&[u8]; 6] = [b"eXIf", b"tEXt", b"zTXt", b"iTXt", b"tIME", b"caBX"];
    let broken = || "this PNG is damaged".to_string();
    if !data.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Err("this isn't a PNG".into());
    }
    let mut out = data[..8].to_vec();
    let mut at = 8;
    loop {
        let head = data.get(at..at + 8).ok_or_else(broken)?;
        let len = u32::from_be_bytes(head[..4].try_into().unwrap()) as usize;
        let chunk = data.get(at..at + 12 + len).ok_or_else(broken)?;
        if !PRIVATE.contains(&&head[4..8]) {
            out.extend(chunk);
        }
        if &head[4..8] == b"IEND" {
            return Ok(out);
        }
        at += 12 + len;
    }
}

// ---------------------------------------------------------------- WebP

type Chunk<'a> = (&'a [u8], &'a [u8]);

fn webp_chunks(data: &[u8]) -> Result<Vec<Chunk<'_>>> {
    let broken = || "this WebP is damaged".to_string();
    if data.len() < 12 || &data[..4] != b"RIFF" || &data[8..12] != b"WEBP" {
        return Err("this isn't a WebP".into());
    }
    let end = (u32::from_le_bytes(data[4..8].try_into().unwrap()) as usize + 8).min(data.len());
    let mut chunks = Vec::new();
    let mut at = 12;
    while at + 8 <= end {
        let len = u32::from_le_bytes(data[at + 4..at + 8].try_into().unwrap()) as usize;
        chunks.push((&data[at..at + 4], data.get(at + 8..at + 8 + len).ok_or_else(broken)?));
        at += 8 + len + (len & 1);
    }
    Ok(chunks)
}

fn build_webp(chunks: &[Chunk]) -> Vec<u8> {
    let mut body = b"WEBP".to_vec();
    for (id, payload) in chunks {
        body.extend(*id);
        body.extend((payload.len() as u32).to_le_bytes());
        body.extend(*payload);
        if payload.len() & 1 == 1 {
            body.push(0);
        }
    }
    let mut out = b"RIFF".to_vec();
    out.extend((body.len() as u32).to_le_bytes());
    out.extend(body);
    out
}

const WEBP_XMP: u8 = 0x04;
const WEBP_EXIF: u8 = 0x08;
const WEBP_ALPHA: u8 = 0x10;
const WEBP_ICC: u8 = 0x20;

pub fn scrub_webp(data: &[u8]) -> Result<Vec<u8>> {
    let mut chunks = webp_chunks(data)?;
    chunks.retain(|(id, _)| *id != b"EXIF" && *id != b"XMP ");
    let mut header = Vec::new();
    if let Some((_, payload)) = chunks.iter().find(|(id, p)| *id == b"VP8X" && !p.is_empty()) {
        header = payload.to_vec();
        header[0] &= !(WEBP_EXIF | WEBP_XMP);
    }
    for chunk in chunks.iter_mut().filter(|(id, _)| *id == b"VP8X") {
        chunk.1 = &header;
    }
    Ok(build_webp(&chunks))
}

/// Attach a colour profile and EXIF to a freshly encoded WebP.
pub fn dress_webp(data: &[u8], width: usize, height: usize, alpha: bool, icc: Option<&[u8]>, exif: Option<&[u8]>) -> Result<Vec<u8>> {
    if icc.is_none() && exif.is_none() {
        return Ok(data.to_vec());
    }
    let mut flags = 0;
    flags |= if icc.is_some() { WEBP_ICC } else { 0 };
    flags |= if exif.is_some() { WEBP_EXIF } else { 0 };
    flags |= if alpha { WEBP_ALPHA } else { 0 };
    let mut header = vec![flags, 0, 0, 0];
    header.extend(&((width - 1) as u32).to_le_bytes()[..3]);
    header.extend(&((height - 1) as u32).to_le_bytes()[..3]);

    let mut chunks: Vec<Chunk> = vec![(b"VP8X", &header)];
    chunks.extend(icc.map(|p| (&b"ICCP"[..], p)));
    chunks.extend(webp_chunks(data)?.into_iter().filter(|(id, _)| *id != b"VP8X"));
    chunks.extend(exif.map(|p| (&b"EXIF"[..], p)));
    Ok(build_webp(&chunks))
}
