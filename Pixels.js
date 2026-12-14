.pragma library

// A 3x5 pixel font, uppercase only, and the helpers that turn a string into a
// grid of lit pixels. Jolt draws its numbers, labels and meters out of these
// blocks rather than out of a font file, so the widget looks the same on every
// machine and the pixel art is the actual typography, not a decoration of it.

var GLYPHS = {
  "0": ["###", "#.#", "#.#", "#.#", "###"],
  "1": ["..#", "..#", "..#", "..#", "..#"],
  "2": ["###", "..#", "###", "#..", "###"],
  "3": ["###", "..#", "###", "..#", "###"],
  "4": ["#.#", "#.#", "###", "..#", "..#"],
  "5": ["###", "#..", "###", "..#", "###"],
  "6": ["###", "#..", "###", "#.#", "###"],
  "7": ["###", "..#", "..#", "..#", "..#"],
  "8": ["###", "#.#", "###", "#.#", "###"],
  "9": ["###", "#.#", "###", "..#", "###"],

  "A": ["###", "#.#", "###", "#.#", "#.#"],
  "B": ["###", "#.#", "##.", "#.#", "###"],
  "C": ["###", "#..", "#..", "#..", "###"],
  "D": ["##.", "#.#", "#.#", "#.#", "##."],
  "E": ["###", "#..", "##.", "#..", "###"],
  "F": ["###", "#..", "##.", "#..", "#.."],
  "G": ["###", "#..", "#.#", "#.#", "###"],
  "H": ["#.#", "#.#", "###", "#.#", "#.#"],
  "I": ["###", ".#.", ".#.", ".#.", "###"],
  "J": ["..#", "..#", "..#", "#.#", "###"],
  "K": ["#.#", "#.#", "##.", "#.#", "#.#"],
  "L": ["#..", "#..", "#..", "#..", "###"],
  "M": ["#.#", "###", "###", "#.#", "#.#"],
  "N": ["##.", "#.#", "#.#", "#.#", "#.#"],
  "O": ["###", "#.#", "#.#", "#.#", "###"],
  "P": ["###", "#.#", "###", "#..", "#.."],
  "Q": ["###", "#.#", "#.#", "###", "..#"],
  "R": ["###", "#.#", "##.", "#.#", "#.#"],
  "S": ["###", "#..", "###", "..#", "###"],
  "T": ["###", ".#.", ".#.", ".#.", ".#."],
  "U": ["#.#", "#.#", "#.#", "#.#", "###"],
  "V": ["#.#", "#.#", "#.#", "#.#", ".#."],
  "W": ["#.#", "#.#", "###", "###", "#.#"],
  "X": ["#.#", "#.#", ".#.", "#.#", "#.#"],
  "Y": ["#.#", "#.#", ".#.", ".#.", ".#."],
  "Z": ["###", "..#", ".#.", "#..", "###"],

  " ": ["...", "...", "...", "...", "..."],
  "-": ["...", "...", "###", "...", "..."],
  ".": ["...", "...", "...", "...", "..#"],
  ",": ["...", "...", "...", "..#", ".#."],
  ":": ["...", "..#", "...", "..#", "..."],
  "%": ["#.#", "..#", ".#.", "#..", "#.#"],
  "/": ["..#", "..#", ".#.", "#..", "#.."],
  "+": ["...", ".#.", "###", ".#.", "..."],
  "!": [".#.", ".#.", ".#.", "...", ".#."],
  "?": ["###", "..#", ".#.", "...", ".#."],
  ">": ["#..", ".#.", "..#", ".#.", "#.."],
  "<": ["..#", ".#.", "#..", ".#.", "..#"],
  "*": ["#.#", ".#.", "###", ".#.", "#.#"]
};

var HEIGHT = 5;
var GAP = 1;

// A grid { width, height, cells: [[x, y], ...] } for one line of text. Unknown
// characters fall back to a blank so a stray symbol cannot break a layout.
function grid(text) {
  var source = String(text == null ? "" : text).toUpperCase();
  var cells = [];
  var x = 0;
  var widest = 0;

  for (var i = 0; i < source.length; i++) {
    var glyph = GLYPHS[source.charAt(i)] || GLYPHS[" "];
    var glyphWidth = glyph[0].length;
    for (var y = 0; y < HEIGHT; y++) {
      for (var gx = 0; gx < glyphWidth; gx++) {
        if (glyph[y].charAt(gx) === "#") cells.push([x + gx, y]);
      }
    }
    x += glyphWidth + GAP;
  }

  widest = Math.max(0, x - GAP);
  return { width: widest, height: HEIGHT, cells: cells };
}

// Width of a line in pixel units, so a caller can center or size around it
// before it instantiates anything.
function gridWidth(text) {
  return grid(text).width;
}

// ---- meters ----------------------------------------------------------------

// Number of lit cells for a percentage, rounded up so a battery that still has
// a few drops left never reads as empty.
function litCells(percent, cells) {
  var total = Math.max(1, Math.round(cells));
  var value = Math.min(100, Math.max(0, Number(percent) || 0));
  if (value <= 0) return 0;
  return Math.max(1, Math.ceil(value / 100 * total));
}

// Battery level as coarse bands: 0 empty, 4 full. Used for the bar glyph and
// for spoken tooltip text.
function level(percent) {
  var value = Number(percent) || 0;
  if (value >= 90) return 4;
  if (value >= 60) return 3;
  if (value >= 35) return 2;
  if (value >= 15) return 1;
  return 0;
}

// ---- formatting ------------------------------------------------------------

function pad2(value) {
  var number = Math.floor(Number(value) || 0);
  return (number < 10 ? "0" : "") + number;
}

// "3H 42M", "42M", "-" - the pixel font has no lowercase, so the shape is
// already the uppercase one.
function duration(hours) {
  if (hours == null) return "-";
  var total = Math.round(Number(hours) * 60);
  if (!isFinite(total) || total <= 0) return "-";
  var h = Math.floor(total / 60);
  var m = total % 60;
  if (h <= 0) return m + "M";
  return h + "H " + pad2(m) + "M";
}

function watts(value) {
  var number = Number(value);
  if (!isFinite(number) || number <= 0) return "0W";
  return (number >= 10 ? Math.round(number) : Math.round(number * 10) / 10) + "W";
}

// Compact process label: the panel row is monospaced and narrow, so long
// binary names are clipped to what fits without an ellipsis glyph. Case is
// left alone — "quickshell" reads better than "QUICKSHELL" in a list.
function shorten(name, max) {
  var text = String(name == null ? "" : name);
  var limit = Math.max(1, Math.round(max));
  return text.length > limit ? text.substring(0, limit) : text;
}

function health(ratio) {
  var value = Number(ratio);
  if (!isFinite(value) || value <= 0) return "-";
  return Math.round(value * 100) + "%";
}
