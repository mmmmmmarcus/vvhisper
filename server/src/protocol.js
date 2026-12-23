import { Denied } from './security.js';
export const MAX_AUDIO = 3_840_000;
export function frame(kind, flags, serialization, payload) {
  const head = Buffer.from([0x11, kind << 4 | flags, serialization << 4, 0, 0, 0, 0, 0]);
  head.writeUInt32BE(payload.length, 4); return Buffer.concat([head, payload]);
}
export function failureFrame(code = 55000031) {
  const message = Buffer.from('Service unavailable'), header = Buffer.from([0x11, 0xf0, 0, 0]);
  const lengths = Buffer.alloc(8); lengths.writeUInt32BE(code); lengths.writeUInt32BE(message.length, 4);
  return Buffer.concat([header, lengths, message]);
}
export class AudioProtocol {
  initialized = false; finished = false; bytes = 0; messages = 0;
  accept(data) {
    if (!Buffer.isBuffer(data) || data.length < 8 || data.length > 32768 || data[0] !== 0x11 || data[3] !== 0 || data.readUInt32BE(4) !== data.length - 8 || ++this.messages > 6000 || this.finished) throw new Denied(400);
    if (!this.initialized) {
      if (data[1] !== 0x10 || data[2] !== 0x10) throw new Denied(400);
      let client; try { client = JSON.parse(data.subarray(8)); } catch { throw new Denied(400); }
      // Only a bounded dictionary is client-controlled. Models, endpoints and provider options are server-owned.
      let words = [];
      const context = client?.request?.corpus?.context;
      if (context !== undefined) {
        if (typeof context !== 'string' || context.length > 20000) throw new Denied(400);
        try { words = JSON.parse(context).hotwords; } catch { throw new Denied(400); }
        if (!Array.isArray(words) || words.length > 100 || words.some(x => typeof x?.word !== 'string' || x.word.length > 256)) throw new Denied(400);
      }
      const request = { model_name: 'bigmodel', enable_itn: true, enable_punc: true, enable_ddc: true, enable_nonstream: false, show_utterances: true, result_type: 'full' };
      // Legacy client hints are validated above but never sent to recognition.
      this.initialized = true;
      return frame(1, 0, 1, Buffer.from(JSON.stringify({ user: { uid: 'vvhisper' }, audio: { format: 'pcm', codec: 'raw', rate: 16000, bits: 16, channel: 1 }, request })));
    }
    if (![0x20, 0x22].includes(data[1]) || data[2] !== 0 || (data.length - 8) % 2 || data.length > 16392) throw new Denied(400);
    this.bytes += data.length - 8;
    if (this.bytes > MAX_AUDIO) throw new Denied(413);
    this.finished = data[1] === 0x22;
    return data;
  }
}

// Reserve before connecting, then before forwarding each additional block of PCM.
// Both ASR passes count, as do retries. Never refund on disconnect.
export class MeteredAudio extends AudioProtocol {
  constructor(store, config, device) {
    super();
    this.reserve = () => {
      store.limit('audio:' + device, 10, config.audioDevice);
      store.limit('audio:global', 10, config.audioDaily);
    };
    this.reserve();
    this.reservedBytes = 10 * 32000;
  }
  accept(data) {
    const packet = super.accept(data);
    if (this.bytes > this.reservedBytes) {
      this.reserve();
      this.reservedBytes += 10 * 32000;
    }
    return packet;
  }
}
