// Against a local Community demo backend and its web app only:
// LUNA_SMOKE_PASSWORD=... node scripts/check-community-playback.mjs http://127.0.0.1:5173
import { chromium, expect } from '@playwright/test'

const baseURL = process.argv[2] || 'http://127.0.0.1:5173'
const password = process.env.LUNA_SMOKE_PASSWORD
if (!password || new URL(baseURL).hostname !== '127.0.0.1') {
  throw new Error('Use a loopback Community demo server and set LUNA_SMOKE_PASSWORD.')
}
const executablePath = process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE
const browser = await chromium.launch({ executablePath })

// Synthetic speech-like playback fixture; no microphone or provider is used.
const rate = 16000
const duration = 3
const wav = Buffer.alloc(44 + rate * duration * 2)
wav.write('RIFF'); wav.writeUInt32LE(wav.length - 8, 4); wav.write('WAVEfmt ', 8)
wav.writeUInt32LE(16, 16); wav.writeUInt16LE(1, 20); wav.writeUInt16LE(1, 22)
wav.writeUInt32LE(rate, 24); wav.writeUInt32LE(rate * 2, 28)
wav.writeUInt16LE(2, 32); wav.writeUInt16LE(16, 34); wav.write('data', 36)
wav.writeUInt32LE(wav.length - 44, 40)
for (let i = 0; i < rate * duration; i++) {
  wav.writeInt16LE(Math.round(5000 * Math.sin(2 * Math.PI * (i < rate ? 300 : 700) * i / rate)), 44 + i * 2)
}

const failures = []
async function check(label, verify) {
  try {
    await verify()
    console.log('PASS:', label)
  } catch (error) {
    failures.push(label)
    console.error('FAIL:', label, error.message)
  }
}

async function open(path, login = true, configure = async () => {}) {
  const page = await browser.newPage({ baseURL, locale: 'zh-CN' })
  page.setDefaultTimeout(8000)
  await page.addInitScript(() => {
    const play = HTMLMediaElement.prototype.play
    HTMLMediaElement.prototype.play = function (...args) {
      if (this.src.startsWith('blob:')) window.lastTestPlayback = this
      return play.apply(this, args)
    }
  })
  await configure(page)
  await page.goto(path)
  if (login) {
    await page.getByLabel('部署密码', { exact: true }).fill(password)
    await page.getByRole('button', { name: '进入工作区', exact: true }).click()
  }
  return page
}

async function assertSeek(page, archivedWav) {
  await page.getByRole('searchbox', { name: '搜索本次会话' }).fill('recorded')
  const seek = page.locator('button.history-search-time')
  await expect(seek).toHaveText('00:01')
  await seek.click()
  await expect.poll(() => page.evaluate(() => window.lastTestPlayback?.currentTime || 0)).toBeGreaterThan(0)
  // The recorded stream can contain final padding. Compare actual samples
  // against input.wav instead of assuming the upload and recording lengths match.
  const played = Buffer.from(await page.evaluate(async () => {
    const response = await fetch(window.lastTestPlayback.src)
    return Array.from(new Uint8Array(await response.arrayBuffer()))
  }))
  const bytesPerSecond = archivedWav.readUInt32LE(28)
  expect(bytesPerSecond).toBeGreaterThan(0)
  expect(played.subarray(44)).toEqual(archivedWav.subarray(44 + bytesPerSecond))
}

try {
  const configPage = await browser.newPage({ baseURL })
  const config = await (await configPage.request.get('/api/config')).json()
  expect(config.community).toBe(true)
  expect(config.demo).toBe(true)
  await configPage.close()

  const immediateRequests = []
  const page = await open('/', true, page => page.on('request', req => immediateRequests.push(new URL(req.url()).pathname)))
  await page.getByLabel('选择 WAV 测试音频', { exact: true })
    .setInputFiles({ name: 'synthetic.wav', mimeType: 'audio/wav', buffer: wav })
  await page.getByRole('button', { name: /^(快速开始|开始同传)$/ }).click()
  const saved = page.waitForResponse(response => new URL(response.url()).pathname === '/api/consumer/history'
    && response.request().method() === 'POST' && response.status() === 201, { timeout: 30000 })
  await page.getByRole('button', { name: '同意并继续', exact: true }).click()
  const record = await (await saved).json()
  await expect(page.getByText('This is a simulated session, not a translation of your speech.', { exact: true })).toBeVisible()
  await check('immediate card plays the full translation without stored segment offsets', async () => {
    const card = page.getByRole('button', { name: /^播放.*完整译文音频$/ }).filter({ hasText: 'This is a simulated session' })
    await expect(card).toHaveCount(1, { timeout: 3500 })
    await card.click()
    await expect.poll(() => page.evaluate(() => window.lastTestPlayback?.currentTime || 0)).toBeGreaterThan(0)
  })
  await check('completed Community session does not poll unsupported model input', async () => {
    // Exceed a retry interval; no audio probe is normal when the config says Community.
    await page.waitForTimeout(2300)
    expect(immediateRequests.some(path => path.endsWith('/audio/input-model'))).toBe(false)
  })

  // Create another record with a non-zero stored timestamp for the same
  // synthetic recording. Community aggregate live rows only have time zero.
  const token = await page.evaluate(() => localStorage.getItem('consumer_access_token'))
  const headers = { Authorization: 'Bearer ' + token }
  const fixture = {
    ...record,
    sourceText: 'recorded source',
    translationText: 'translated synthetic source',
    units: [{ id: 'timed-unit', source: 'recorded source', text: 'translated synthetic source', startMs: 1000 }],
  }
  const historyResponse = await page.request.post('/api/consumer/history', { data: fixture, headers })
  expect(historyResponse.status()).toBe(201)
  const history = await historyResponse.json()
  const original = await page.request.get(
    `/api/consumer/history/${history.id}/audio/input?sessionId=${encodeURIComponent(history.sessionId)}`, { headers },
  )
  expect(original.ok()).toBe(true)
  const archivedWav = await original.body()
  const shareResponse = await page.request.post('/api/consumer/shares', { data: { historyId: history.id }, headers })
  expect(shareResponse.status()).toBe(201)
  const share = await shareResponse.json()

  await check('history timestamp seeks into raw input.wav', async () => {
    const historyPage = await open('/history/' + history.id)
    try { await assertSeek(historyPage, archivedWav) } finally { await historyPage.close() }
  })

  const shareResponses = []
  await check('shared timestamp seeks into raw input.wav', async () => {
    const sharedPage = await open(share.path, false, page => {
      page.on('response', r => {
        if (r.ok()) shareResponses.push(new URL(r.url()).pathname)
      })
    })
    try { await assertSeek(sharedPage, archivedWav) } finally { await sharedPage.close() }
  })
  await check('share downloads only the named primary translation', async () => {
    expect(shareResponses.filter(path => path.endsWith('/audio/output-' + history.targetLanguage))).toHaveLength(1)
    expect(shareResponses.filter(path => path.endsWith('/audio/output'))).toHaveLength(0)
  })

  await check('share falls back to the legacy alias if the primary named track is missing', async () => {
    const aliasPage = await open(share.path, false, async page => {
      await page.route('**/audio/output-' + history.targetLanguage + '?*', route => route.fulfill({ status: 404 }))
    })
    try {
      const card = aliasPage.getByRole('button', { name: /^播放.*完整译文音频$/ }).filter({ hasText: 'translated synthetic source' })
      await expect(card).toBeVisible()
      await card.click()
      await expect.poll(() => aliasPage.evaluate(() => window.lastTestPlayback?.currentTime || 0)).toBeGreaterThan(0)
    } finally { await aliasPage.close() }
  })
  await page.close()
  if (failures.length) throw new Error(failures.length + ' playback checks failed')
} finally {
  await browser.close()
}
