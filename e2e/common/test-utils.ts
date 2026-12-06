import { readFileSync } from 'node:fs'

export async function waitFor<T>(
  label: string,
  probe: () => Promise<T>,
  predicate: (value: T) => boolean = Boolean,
  timeoutMs = 90_000,
  intervalMs = 150,
): Promise<T> {
  const deadline = Date.now() + timeoutMs
  let lastValue: T | undefined
  let lastError: unknown

  while (Date.now() < deadline) {
    try {
      lastValue = await probe()
      lastError = undefined
      if (predicate(lastValue)) {
        return lastValue
      }
    } catch (err) {
      lastError = err
    }
    await new Promise((resolve) => setTimeout(resolve, intervalMs))
  }

  const detail = lastError
    ? `last error: ${String(lastError)}`
    : `last value: ${JSON.stringify(lastValue)}`
  throw new Error(`Timed out waiting for ${label} after ${timeoutMs}ms (${detail})`)
}

export interface PngInfo {
  valid: boolean
  width: number
  height: number
  bytes: number
}

const PNG_MAGIC = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])

export function inspectPng(filePath: string): PngInfo {
  const buf = readFileSync(filePath)
  if (
    buf.length < 24 ||
    !buf.subarray(0, 8).equals(PNG_MAGIC) ||
    buf.subarray(12, 16).toString('ascii') !== 'IHDR'
  ) {
    return { valid: false, width: 0, height: 0, bytes: buf.length }
  }
  const width = buf.readUInt32BE(16)
  const height = buf.readUInt32BE(20)
  return {
    valid: width > 0 && height > 0,
    width,
    height,
    bytes: buf.length,
  }
}
