// What the command line passes on, word for word, with a stand-in for the
// app that answers with the command and input it was given. Needs no Mac.
import { describe, expect, test } from 'bun:test'
import { spawnSync } from 'node:child_process'
import { chmodSync, mkdtempSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const bin = join(import.meta.dir, '..', 'src', 'bin.ts')
const dir = mkdtempSync(join(tmpdir(), 'bl-words-'))
function standIn(name: string, script: string) {
  const file = join(dir, name)
  writeFileSync(file, `#!/bin/sh\n${script}\n`)
  chmodSync(file, 0o755)
  return file
}
const echo = standIn('echo', `printf '{"version":1,"ok":true,"data":{"command":"%s","input":%s}}' "$2" "$3"`)

function run(app: string, ...args: string[]) {
  const r = spawnSync('bun', [bin, ...args, '--json'], { encoding: 'utf8', maxBuffer: Infinity, env: { ...process.env, BETTERLINK_APP_BINARY: app } })
  return { code: r.status, json: JSON.parse(r.stdout) }
}

describe('the command line', () => {
  test('a guard given false stays false', () => {
    const cases: [string[], string][] = [
      [['sidebar', 'remove', 'abc', '--withContents'], 'withContents'],
      [['bar', 'run', 'data.clear', '--confirm'], 'confirm'],
      [['default-apps', 'remove', '--extension', 'md', '--restore'], 'restore'],
      [['sidebar', 'import', '--from', 'arc', '--replace'], 'replace'],
    ]
    for (const [args, option] of cases) {
      expect(run(echo, ...args, 'false').json.input[option]).toBe(false)
      expect(run(echo, ...args, 'true').json.input[option]).toBe(true)
      expect(run(echo, ...args).json.input[option]).toBe(true)
    }
    expect(run(echo, 'sidebar', 'remove', 'abc', '--with-contents=false').json.input.withContents).toBe(false)
    const odd = run(echo, 'bar', 'run', 'data.clear', '--confirm=yes')
    expect(odd.code).not.toBe(0)
    expect(odd.json.message).toBe('--confirm takes true or false, not "yes".')
  }, 30000)

  test('a word the command has no place for is refused, and nothing is sent', () => {
    for (const args of [['agent-skill', 'remove', 'claude-code'], ['default-apps', 'apply', 'md'], ['tabs', 'close', '12', '34'], ['tour', 'reset', 'sidebar'], ['bar', 'search', 'two', 'words']]) {
      const r = run(echo, ...args)
      expect(r.code).not.toBe(0)
      expect(r.json.code).toBe('REFUSED')
      expect(r.json.message).toContain(`has no place for "${args.at(-1)}", so nothing was done`)
    }
    expect(run(echo, 'tabs', 'close', '12', '34').json.message).toContain('separate several with commas')
  }, 30000)

  test('words that belong to an option or the command pass through', () => {
    expect(run(echo, 'tabs', 'close', '12,34').json.input.tabs).toEqual([12, 34])
    expect(run(echo, 'rules', 'add', '--kind', 'contains', '--pattern', 'false', '--profile', 'Work').json.input).toEqual({ kind: 'contains', pattern: 'false', profile: 'Work' })
    expect(run(echo, 'rules', 'list', '--all', '--token-limit', '500').json.input).toEqual({ all: true })
    expect(run(echo, 'bar', 'search', 'two words').json.input.query).toBe('two words')
  }, 30000)

  test('a long answer arrives whole', () => {
    const big = standIn('big', `printf '{"version":1,"ok":true,"data":"'; head -c 3000000 /dev/zero | tr '\\0' a; printf '"}'`)
    expect(run(big, 'status').json.length).toBe(3000000)
  }, 30000)
})
