const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const encodedPairs = Array.from(
  { length: 4096 },
  (_, value) => alphabet[value >> 6] + alphabet[value & 63]
);
const sextets = new Uint8Array(128).fill(255);
for (let index = 0; index < alphabet.length; index += 1) {
  sextets[alphabet.charCodeAt(index)] = index;
}

export function bytesFromBase64(base64) {
  if (!base64) return new Uint8Array();
  const input = String(base64);
  const bytes = new Uint8Array(Math.ceil(input.length * 3 / 4));
  let length = 0;
  let buffer = 0;
  let bits = 0;

  for (let index = 0; index < input.length; index += 1) {
    const code = input.charCodeAt(index);
    const value = code < 128 ? sextets[code] : 255;
    if (value === 255) continue;
    buffer = ((buffer << 6) | value) & 0xffff;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      bytes[length] = (buffer >> bits) & 0xff;
      length += 1;
    }
  }

  return bytes.slice(0, length);
}

export function base64FromBytes(bytes) {
  const completeLength = bytes.length - bytes.length % 3;
  const output = new Array(Math.ceil(bytes.length / 3));
  let chunk = 0;

  for (let index = 0; index < completeLength; index += 3) {
    const combined = (bytes[index] << 16) | (bytes[index + 1] << 8) | bytes[index + 2];
    output[chunk] = encodedPairs[combined >> 12] + encodedPairs[combined & 4095];
    chunk += 1;
  }

  if (bytes.length - completeLength === 1) {
    output[chunk] = `${encodedPairs[bytes[completeLength] << 4]}==`;
  } else if (bytes.length - completeLength === 2) {
    const combined = (bytes[completeLength] << 8) | bytes[completeLength + 1];
    output[chunk] = `${encodedPairs[combined >> 4]}${alphabet[(combined & 15) << 2]}=`;
  }

  return output.join("");
}
