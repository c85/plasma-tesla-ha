//! Renders a number (battery percentage or range) into a tray icon. Windows tray icons cannot carry text
//! next to them, so the number *is* the icon: chunky 3x5 pixel digits with a dark outline, readable on light
//! and dark taskbars. The colour is chosen by the panel.

pub const SIZE: usize = 32;

/// 3x5 digit bitmaps, one row per entry, MSB = leftmost pixel.
const GLYPHS: [[u8; 5]; 10] = [
    [0b111, 0b101, 0b101, 0b101, 0b111], // 0
    [0b010, 0b110, 0b010, 0b010, 0b111], // 1
    [0b111, 0b001, 0b111, 0b100, 0b111], // 2
    [0b111, 0b001, 0b111, 0b001, 0b111], // 3
    [0b101, 0b101, 0b111, 0b001, 0b001], // 4
    [0b111, 0b100, 0b111, 0b001, 0b111], // 5
    [0b111, 0b100, 0b111, 0b101, 0b111], // 6
    [0b111, 0b001, 0b001, 0b001, 0b001], // 7
    [0b111, 0b101, 0b111, 0b101, 0b111], // 8
    [0b111, 0b101, 0b111, 0b001, 0b111], // 9
];

const OUTLINE: [u8; 4] = [16, 16, 16, 235];

#[cfg(test)]
const GREEN: [u8; 3] = [46, 204, 113];
#[cfg(test)]
const WHITE: [u8; 3] = [245, 245, 245];

/// RGBA pixels (SIZE x SIZE) showing `value` (clamped to 0..=999).
pub fn number_rgba(value: u16, color: [u8; 3]) -> Vec<u8> {
    let text = value.min(999).to_string();
    // Bigger digits when there are fewer of them: 1 digit -> 5x, 2 -> 4x, 3 -> 3x.
    let (scale, gap) = match text.len() {
        1 => (5, 0),
        2 => (4, 4),
        _ => (3, 2),
    };
    let n = text.len();
    let width = n * 3 * scale + (n - 1) * gap;
    let height = 5 * scale;
    let (x0, y0) = ((SIZE - width) / 2, (SIZE - height) / 2);

    let mut mask = vec![false; SIZE * SIZE];
    for (i, ch) in text.bytes().enumerate() {
        let glyph = GLYPHS[(ch - b'0') as usize];
        for (r, row) in glyph.iter().enumerate() {
            for c in 0..3 {
                if row & (0b100 >> c) == 0 {
                    continue;
                }
                for dy in 0..scale {
                    for dx in 0..scale {
                        let x = x0 + i * (3 * scale + gap) + c * scale + dx;
                        let y = y0 + r * scale + dy;
                        mask[y * SIZE + x] = true;
                    }
                }
            }
        }
    }

    let at = |x: isize, y: isize| x >= 0 && y >= 0 && (x as usize) < SIZE && (y as usize) < SIZE && mask[y as usize * SIZE + x as usize];
    let mut out = vec![0u8; SIZE * SIZE * 4];
    for y in 0..SIZE as isize {
        for x in 0..SIZE as isize {
            let px = if at(x, y) {
                [color[0], color[1], color[2], 255]
            } else if (-1..=1).any(|dy| (-1..=1).any(|dx| at(x + dx, y + dy))) {
                OUTLINE
            } else {
                continue;
            };
            let i = (y as usize * SIZE + x as usize) * 4;
            out[i..i + 4].copy_from_slice(&px);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn count(rgba: &[u8], color: [u8; 3]) -> usize {
        rgba.chunks(4).filter(|p| p[..3] == color && p[3] == 255).count()
    }

    #[test]
    fn renders_every_width_without_overflow() {
        for pct in [0u16, 7, 42, 99, 100, 412, 5000] {
            let img = number_rgba(pct, GREEN);
            assert_eq!(img.len(), SIZE * SIZE * 4);
            assert!(count(&img, GREEN) > 20, "digits visible for {pct}");
        }
    }

    #[test]
    fn digits_are_distinct() {
        assert_ne!(number_rgba(10, WHITE), number_rgba(11, WHITE));
        assert_ne!(number_rgba(8, WHITE), number_rgba(9, WHITE));
    }

    #[test]
    fn has_outline_and_transparent_corners() {
        let img = number_rgba(50, WHITE);
        assert!(img.chunks(4).any(|p| p[..] == OUTLINE));
        assert_eq!(&img[0..4], &[0, 0, 0, 0]);
    }
}
