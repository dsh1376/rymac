// Generates golden outputs of the original frontend decoders for the Swift
// RykenAnalyzer differential tests. Usage: bun golden.js > golden.json
const fs = require("fs");
const dir = __dirname;
const src = ["pd.js", "notes.js", "ufcs.js"].map((f) => fs.readFileSync(`${dir}/${f}`, "utf8")).join("\n");
const api = new Function(src + "\nreturn { Gz, notes, N3, yye };")();

let seed = 0x5eed1234;
function rnd() {
  seed |= 0; seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
}
const ri = (n) => Math.floor(rnd() * n);
const u32le = (v) => [v & 255, (v >>> 8) & 255, (v >>> 16) & 255, (v >>> 24) & 255];
const u32 = () => (ri(65536) * 65536 + ri(65536)) >>> 0;

function pdo(kind) {
  switch (kind) {
    case 0: return ((0 << 30) | (ri(8) << 23) | (ri(4) << 20) | ((100 + ri(300)) << 10) | ri(1024)) >>> 0; // fixed
    case 1: return ((1 << 30) | (ri(1024) << 20) | (ri(1024) << 10) | ri(1024)) >>> 0; // battery
    case 2: return ((2 << 30) | (ri(1024) << 20) | (ri(1024) << 10) | ri(1024)) >>> 0; // variable
    default: return ((3 << 30) | (ri(4) << 28) | (ri(2) << 27) | (ri(512) << 17) | (ri(256) << 8) | ri(256)) >>> 0; // APDO
  }
}

function pdMessage() {
  const style = ri(10);
  let type = ri(32), n = ri(8), ext = rnd() < 0.2 ? 1 : 0;
  if (style < 3) { type = 1; n = 1 + ri(7); ext = 0; }          // Source_Capabilities
  else if (style < 5) { type = 2; n = 1; ext = 0; }             // Request
  else if (style < 6) { type = 9; n = 2; ext = 0; }             // EPR_Request
  else if (style < 7) { type = 17; n = 1 + ri(7); ext = 1; }    // EPR_Source_Capabilities
  const header = (ext << 15) | (n << 12) | (ri(8) << 9) | (ri(2) << 8) | (ri(4) << 6) | (ri(2) << 5) | type;
  const sop = [0xe0, 0xc0, 0xe0 | ri(16), ri(256)][ri(4)];
  const bytes = [sop, header & 255, (header >> 8) & 255];
  if (ext) {
    const eh = (ri(2) << 15) | (ri(3) << 11) | (ri(2) << 10) | ri(512);
    bytes.push(eh & 255, (eh >> 8) & 255);
  }
  for (let k = 0; k < n; k++) {
    let v;
    if (type === 1 || type === 17) v = pdo(k === 0 ? 0 : ri(4));
    else if (type === 2 || (type === 9 && k === 0)) v = (((1 + ri(7)) << 28) | (ri(64) << 22) | (ri(1 << 12) << 10) | ri(1024)) >>> 0;
    else if (type === 9) v = pdo(ri(4));
    else v = u32();
    bytes.push(...u32le(v));
  }
  bytes.push(...u32le(u32()));
  const cut = rnd() < 0.1 ? ri(bytes.length) : bytes.length;
  return bytes.slice(0, cut);
}

function capProjection(c) {
  const keys = ["supplyType", "apdoType", "voltageV", "maxCurrentA", "minVoltageV", "maxVoltageV", "maxPowerW",
    "maxCurrent15A", "maxCurrent20A", "pdpW", "ppsPowerLimited", "peakCurrent", "eprCapable", "dualRolePower"];
  const o = {};
  for (const k of keys) if (c[k] !== undefined) o[k] = c[k];
  return o;
}

const pd = [];
let lastSourceCaps = [];
const realistic = [
  // Source_Capabilities: 5V 3A, 9V 3A, 15V 3A, 20V 3.25A fixed + PPS 3.3-11V 5A
  [0xe0, 0xa1, 0x51, ...u32le(0x0801912c), ...u32le(0x0002d12c), ...u32le(0x0004b12c), ...u32le(0x00064145), ...u32le(0xc0dc2164), 1, 2, 3, 4],
  // Request position 2, 3A
  [0xe0, 0x82, 0x10, ...u32le(0x2304b12c), 5, 6, 7, 8],
  // GoodCRC, Accept, PS_RDY
  [0xe0, 0x41, 0x01, 9, 9, 9, 9], [0xe0, 0x63, 0x03, 9, 9, 9, 9], [0xe0, 0x66, 0x05, 9, 9, 9, 9],
];
for (let i = 0; i < 600; i++) {
  const bytes = i < realistic.length ? realistic[i] : pdMessage();
  const m = api.Gz(bytes);
  if (m && m.messageType === "Source_Capabilities") lastSourceCaps = m.detailed && m.detailed.capabilities ? m.detailed.capabilities : [];
  api.notes.lastSourceCaps = lastSourceCaps;
  const note = api.notes.buildNote(m);
  let out = null;
  if (m) {
    // The original prints a CRC with the top bit set as "0x0-9389DD" (signed
    // toString plus padStart). Compare the unsigned value instead.
    const crcText = m.crc.replace("0x", "").replace(/^0+(?=-)/, "");
    out = {
      name: m.messageType,
      header: m.header,
      headerHex: m.headerHex,
      dataObjects: m.dataObjectsRaw.map((v) => v >>> 0),
      crc: parseInt(crcText, 16) >>> 0,
      extendedHeader: m.extendedHeader || null,
      extendedDataBytesHex: m.extendedDataBytesHex ?? null,
      capabilities: m.detailed.capabilities ? m.detailed.capabilities.map(capProjection) : null,
      rdo: m.detailed.rdo ? m.detailed.rdo.raw >>> 0 : null,
      copyOfPDO: m.detailed.copyOfPDO ? capProjection(m.detailed.copyOfPDO) : null,
      note,
    };
  }
  pd.push({ bytes, out });
}

function ufcsMessage() {
  const pre = rnd() < 0.3 ? [0xaa] : [];
  const style = ri(10);
  let type = ri(4);
  if (style < 4) type = 1; else if (style < 7) type = 0; else if (style < 8) type = 2;
  const header = (ri(8) << 13) | (ri(16) << 9) | (ri(64) << 3) | type;
  const bytes = [...pre, (header >> 8) & 255, header & 255];
  if (type === 0) bytes.push(ri(18));
  else if (type === 1) {
    const cmd = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 255, ri(256)][ri(13)];
    const len = { 1: 8 * (1 + ri(4)), 2: 8, 3: 8, 4: 8, 5: 8, 6: 8, 7: 4, 8: 2, 9: 4, 10: 9, 11: 40, 255: 2 }[cmd] ?? ri(10);
    const L = rnd() < 0.1 ? ri(12) : len;
    bytes.push(cmd, L);
    for (let k = 0; k < L; k++) bytes.push(ri(256));
  } else if (type === 2) {
    const L = ri(10);
    bytes.push(ri(256), ri(256), L);
    for (let k = 0; k < L; k++) bytes.push(ri(256));
  } else for (let k = 0; k < ri(6); k++) bytes.push(ri(256));
  bytes.push(ri(256));
  if (rnd() < 0.08) bytes.splice(ri(bytes.length), 1);
  return bytes;
}

const ufcs = [];
for (let i = 0; i < 600; i++) {
  const bytes = ufcsMessage();
  const m = api.N3(bytes);
  ufcs.push({
    bytes,
    out: m && {
      header: m.header.raw, kind: m.messageType, commandName: m.commandName,
      command: m.command ? m.command.code : null, vendor: m.vendor ? m.vendor.id : null,
      dataLength: m.dataLength, dataHex: m.dataHex ?? null, crc: m.crc, rawHex: m.rawHex,
      detailed: m.detailed, summary: api.yye(m),
    },
  });
}

console.log(JSON.stringify({ pd, ufcs }));
