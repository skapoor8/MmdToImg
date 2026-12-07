import { spawn, type ChildProcess } from 'node:child_process'
import { decodeMultiStream, encode } from '@msgpack/msgpack'

export class Editor {
  private child?: ChildProcess
  private seq = 0
  private stderrChunks: string[] = []
  private pending = new Map<
    number,
    { resolve: (value: unknown) => void; reject: (err: Error) => void }
  >()

  async start(initLua: string, cwd: string, env: NodeJS.ProcessEnv = process.env): Promise<void> {
    this.child = spawn('nvim', ['--embed', '--headless', '-u', initLua, '-i', 'NONE', '-n'], {
      cwd,
      env,
      stdio: ['pipe', 'pipe', 'pipe'],
    })

    this.child.stderr?.on('data', (chunk: Buffer) => {
      this.stderrChunks.push(chunk.toString('utf8'))
    })

    this.child.on('exit', (code, signal) => {
      const err = new Error(
        `nvim exited unexpectedly (code=${String(code)}, signal=${String(signal)}): ${this.stderr()}`,
      )
      for (const req of this.pending.values()) {
        req.reject(err)
      }
      this.pending.clear()
    })

    void (async () => {
      try {
        for await (const msg of decodeMultiStream(this.child!.stdout!)) {
          const [kind, id, err, val] = msg as [number, number, unknown, unknown]
          if (kind !== 1) continue
          const req = this.pending.get(id)
          if (!req) continue
          this.pending.delete(id)
          if (err) req.reject(new Error(JSON.stringify(err)))
          else req.resolve(val)
        }
      } catch {
        // Stream closes cleanly on stop().
      }
    })()

    await this.request('nvim_ui_attach', [120, 40, { rgb: true, ext_linegrid: true }])
  }

  request<T>(method: string, args: unknown[] = []): Promise<T> {
    if (!this.child?.stdin) {
      return Promise.reject(new Error('Editor has not been started'))
    }
    const id = ++this.seq
    return new Promise<T>((resolve, reject) => {
      this.pending.set(id, { resolve: (v) => resolve(v as T), reject })
      this.child!.stdin!.write(encode([0, id, method, args]))
    })
  }

  lua<T>(code: string, ...args: unknown[]): Promise<T> {
    return this.request<T>('nvim_exec_lua', [code, args])
  }

  value<T>(expr: string, ...args: unknown[]): Promise<T> {
    return this.lua<T>(`return ${expr}`, ...args)
  }

  async command(cmd: string): Promise<void> {
    await this.request('nvim_command', [cmd])
  }

  async keys(input: string): Promise<void> {
    await this.request('nvim_input', [input])
  }

  stderr(): string {
    return this.stderrChunks.join('')
  }

  async stop(): Promise<void> {
    if (!this.child) return
    const child = this.child
    this.child = undefined
    try {
      await this.request('nvim_command', ['qa!'])
    } catch {
      child.kill('SIGKILL')
    }
    await new Promise<void>((resolve) => {
      if (child.exitCode !== null || child.killed) {
        resolve()
        return
      }
      child.once('exit', () => resolve())
      setTimeout(() => {
        child.kill('SIGKILL')
        resolve()
      }, 2000)
    })
  }
}
