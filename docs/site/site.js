const $ = (s, root = document) => root.querySelector(s)
const $$ = (s, root = document) => [...root.querySelectorAll(s)]
const root = document.documentElement
const still = matchMedia('(prefers-reduced-motion: reduce)')
const small = matchMedia('(max-width: 960px)')
const gutters = matchMedia('(max-width: 1439px)')

function make(tag, props = {}, ...kids) {
  const e = Object.assign(document.createElement(tag), props)
  e.append(...kids)
  return e
}

function choices(box, items, picked, choose) {
  const buttons = items.map(([id, label]) => {
    const b = make('button', { type: 'button', textContent: label })
    b.setAttribute('role', 'radio')
    b.onclick = () => select(id)
    b.dataset.id = id
    return b
  })
  const select = id => {
    for (const b of buttons) {
      const on = b.dataset.id === id
      b.setAttribute('aria-checked', on)
      b.tabIndex = on ? 0 : -1
    }
    choose(id)
  }
  box.onkeydown = e => {
    const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key]
    if (!step) return
    e.preventDefault()
    const next = buttons[(buttons.indexOf(document.activeElement) + step + buttons.length) % buttons.length]
    next.focus()
    next.click()
  }
  box.append(...buttons)
  select(picked)
  return buttons
}

const sounds = Object.fromEntries(['start', 'stop', 'fail'].map(n => [n, Object.assign(new Audio(`site/${n}.wav`), { preload: 'none' })]))
function play(name) {
  sounds[name].currentTime = 0
  return sounds[name].play().catch(() => {})
}
for (const b of $$('[data-sound]')) {
  b.onclick = () => {
    play(b.dataset.sound)
    b.classList.add('on')
    setTimeout(() => b.classList.remove('on'), 360)
  }
}

/* The demo: the same rules as the app. Hold to talk, or tap to start and stop. */
const passages = [
  "Running ten minutes late. Start without me and I'll read the notes on the train.",
  "Let's move the call to Friday at four, and please invite the design team.",
  "The second chapter is stronger now. I would cut the last line and end on the question.",
  "Pick up bread, tomatoes and coffee on the way home, and call me when you're close.",
]
const stage = $('.stage'), talk = $('.talk'), said = $('.said'), pill = $('.pill'), voice = $('.voice'), wave = $('path', voice)
const letters = $$('h1 > span').flatMap(line => {
  const all = [...line.textContent].map(c => make('i', { textContent: c === ' ' ? '\u00a0' : c }))
  line.replaceChildren(...all)
  return all
})
const bars = Array.from({ length: 13 }, () => pill.appendChild(make('i')))
let recording = false, latched = false, byHand = false, began = 0, power = 0, turn = 0, frame = 0, onStage = true

const loud = t => t < 0 ? 0 : (0.25 + 0.75 * Math.abs(Math.sin(t * 7.3 + Math.sin(t * 2.1) * 2))) * (0.5 + 0.5 * Math.sin(t * 1.7 + 1))

function drawVoice(t) {
  const w = voice.clientWidth, h = voice.clientHeight, speed = 620
  let d = ''
  for (let x = 0; x <= w; x += 4) {
    const near = Math.min(1, (w - x) / (w * 0.4))
    const y = h / 2 + power * near * loud(t + 9 - x / speed) * h * 0.46 * Math.sin((x - t * speed) * 0.052)
    d += (x ? 'L' : 'M') + x + ' ' + y.toFixed(1)
  }
  wave.setAttribute('d', d)
}

function draw(now) {
  const t = now / 1000
  power += ((recording ? 1 : 0) - power) * 0.12
  const resting = !recording && power < 0.01
  drawVoice(t)
  letters.forEach((l, i) => {
    const v = power * loud(t + 9 - i * 0.055)
    l.style.fontVariationSettings = resting ? '' : `"wght" ${780 - 430 * v}, "wdth" ${112 - 24 * v}`
  })
  bars.forEach((b, i) => { b.style.transform = `scaleY(${0.13 + 0.87 * power * loud(t + 9 - i * 0.07)})` })
  frame = resting ? 0 : requestAnimationFrame(draw)
}
const run = () => { frame ||= requestAnimationFrame(draw) }

function begin(hand) {
  recording = true
  latched = false
  byHand = hand
  began = performance.now()
  talk.classList.add('down')
  pill.classList.add('on')
  if (hand) {
    said.setAttribute('aria-live', 'polite')
    play('start')
  }
  if (!still.matches) run()
}

function stop() {
  recording = false
  talk.classList.remove('down')
  pill.classList.remove('on')
}

function finish() {
  const secs = (performance.now() - began) / 1000
  stop()
  if (byHand) play('stop')
  const words = passages[turn++ % passages.length].split(' ').slice(0, Math.max(3, Math.round(secs * 2.8)))
  said.replaceChildren(...words.map((w, i) => {
    const s = make('span', { textContent: w + ' ' })
    s.style.setProperty('--i', i)
    return s
  }))
}

function press() {
  if (recording && !byHand) stop()
  if (recording) finish()
  else begin(true)
}

function release() {
  if (!recording || !byHand || latched) return
  if (performance.now() - began < 400) {
    latched = true
    talk.classList.remove('down')
  } else finish()
}

talk.onpointerdown = e => { talk.setPointerCapture(e.pointerId); press() }
talk.onpointerup = release
talk.onpointercancel = () => recording && stop()
talk.onclick = e => { if (!e.detail) { press(); latched = recording } }
talk.oncontextmenu = e => e.preventDefault()
const typing = e => e.target === talk && (e.key === ' ' || e.key === 'Enter')
addEventListener('keydown', e => {
  if (e.code === 'Escape' && recording) return stop()
  if (typing(e)) e.preventDefault()
  if (e.repeat) return
  if (typing(e) || (e.code === 'MetaRight' && onStage)) press()
  else if (recording && byHand && !latched) stop()
})
addEventListener('keyup', e => {
  if (typing(e)) e.preventDefault()
  if (typing(e) || e.code === 'MetaRight') release()
})
addEventListener('blur', () => recording && stop())
new IntersectionObserver(([e]) => {
  onStage = e.isIntersecting
  if (!onStage && recording) stop()
}, { rootMargin: '-80px 0px 0px' }).observe(stage)

setTimeout(() => {
  if (recording || turn || still.matches || !onStage) return
  begin(false)
  setTimeout(() => recording && !byHand && finish(), 2500)
}, 1300)

/* Accents: words right in 1,000, from app/models.blood. */
const models = [['Parakeet Ultra', 632], ['Phonon 2.5', 358], ['Bark 3.0 Clean', 448], ['Parakeet v2', 465], ['Parakeet Redux', 220], ['Parakeet 110M', 228], ['TinyASR', 38], ['Parakeet Unified', 614], ['Cohere Transcribe 2 Nano', 335], ['Cohere Transcribe 2', 1405]]
const accents = {
  'Any': [889, 877, 816, 877, 856, 845, 783, 874, 896, 905],
  'American': [899, 893, 822, 885, 876, 859, 800, 883, 907, 913],
  'British': [887, 873, 819, 878, 847, 840, 787, 876, 897, 905],
  'Catalan': [884, 871, 805, 872, 861, 826, 778, 862, 901, 903],
  'Chinese': [884, 869, 822, 874, 847, 848, 769, 875, 893, 903],
  'Eastern European': [913, 902, 861, 904, 896, 887, 835, 894, 918, 920],
  'Egyptian': [929, 922, 859, 921, 915, 906, 852, 919, 932, 939],
  'Indian': [898, 876, 812, 894, 855, 863, 778, 889, 900, 908],
  'Indonesian': [831, 815, 761, 832, 780, 796, 658, 827, 840, 862],
  'Irish': [897, 885, 831, 886, 859, 857, 799, 888, 902, 911],
  'Italian': [917, 912, 844, 904, 897, 884, 818, 893, 917, 921],
  'Jamaican': [848, 830, 767, 839, 786, 782, 715, 843, 871, 884],
  'Kenyan': [857, 839, 778, 835, 811, 792, 733, 835, 868, 879],
  'Latin American': [925, 910, 873, 909, 896, 895, 867, 918, 922, 931],
  'Lithuanian': [926, 921, 836, 912, 907, 896, 821, 905, 930, 939],
  'Nigerian': [878, 853, 774, 859, 836, 801, 766, 861, 890, 902],
  'Scottish': [899, 884, 865, 891, 873, 874, 827, 905, 910, 915],
  'South African': [918, 918, 878, 921, 895, 887, 832, 920, 924, 936],
  'Spanish': [887, 878, 828, 875, 856, 843, 778, 869, 885, 901],
  'Vietnamese': [813, 804, 723, 807, 775, 768, 674, 788, 834, 850],
}
const region = { US: 'American', GB: 'British', IN: 'Indian', IE: 'Irish', KE: 'Kenyan', NG: 'Nigerian', ZA: 'South African', JM: 'Jamaican' }[(navigator.language.split('-')[1] || '').toUpperCase()]

function random(seed) {
  return () => ((seed = Math.imul(seed ^ (seed >>> 15), 2246822519) + 0x9e3779b9 | 0) >>> 0) / 2 ** 32
}

const rows = models.map(([name, mb], m) => {
  const canvas = make('canvas'), score = make('span', { className: 'score' })
  const li = make('li', {}, make('div', {}, make('strong', { textContent: name }), make('small', { textContent: `${mb} MB` })), canvas, score)
  li.id = `model-${m}`
  const next = random(m * 977 + 31)
  const height = Array.from({ length: 100 }, (_, i) => 0.24 + 0.76 * Math.abs(Math.sin(i * 0.31 + m) * Math.sin(i * 0.093 + m * 2)) * (0.6 + 0.4 * next()))
  const order = height.map((_, i) => [next(), i]).sort((a, b) => a[0] - b[0]).map(p => p[1])
  const now = new Float32Array(100)
  let goal = height, ticking = 0
  const paint = () => {
    const w = canvas.clientWidth, h = canvas.clientHeight, r = devicePixelRatio, step = w / 100, thick = Math.min(4, step * 0.5)
    if (canvas.width !== Math.round(w * r)) { canvas.width = w * r; canvas.height = h * r }
    const c = canvas.getContext('2d')
    c.setTransform(r, 0, 0, r, 0, 0)
    c.clearRect(0, 0, w, h)
    c.fillStyle = '#fffafa'
    let moving = false
    for (let i = 0; i < 100; i++) {
      now[i] += (goal[i] - now[i]) * (still.matches ? 1 : 0.13)
      if (Math.abs(goal[i] - now[i]) > 0.004) moving = true
      const tall = Math.max(thick, now[i] * h)
      c.beginPath()
      c.roundRect(i * step + (step - thick) / 2, (h - tall) / 2, thick, tall, thick / 2)
      c.fill()
    }
    ticking = moving ? requestAnimationFrame(paint) : 0
  }
  const wake = () => { ticking ||= requestAnimationFrame(paint) }
  new ResizeObserver(wake).observe(canvas)
  return {
    li,
    show(value, at) {
      const right = Math.round(value / 10), wrong = new Set(order.slice(0, 100 - right))
      goal = height.map((x, i) => wrong.has(i) ? 0 : x)
      score.replaceChildren(right, make('span', { className: 'unseen', textContent: ' of 100 words right' }))
      li.style.setProperty('--at', at)
      wake()
    },
  }
})
$('.models').append(...rows.map(r => r.li))
choices($('.accents .chips'), Object.keys(accents).map(a => [a, a]), region || 'Any', a => {
  const ranked = accents[a].map((v, i) => [v, i]).sort((x, y) => y[0] - x[0])
  ranked.forEach(([v, i], at) => rows[i].show(v, at))
  $('.models').setAttribute('aria-owns', ranked.map(([, i]) => `model-${i}`).join(' '))
})

/* Shortcuts */
const triggers = {
  hold_tap: ['Hold, or tap to start and stop', k => `Hold ${k}, speak, then let go.`, 'u8 D30 u12 d4 W30 d4 u12'],
  hold: ['Hold while you speak', k => `Hold ${k}, speak, then let go.`, 'u14 D70 u16'],
  tap: ['Tap to start and stop', k => `Press ${k}, speak, then press it again.`, 'u12 d4 W66 d4 u14'],
  double_tap: ['Double tap to start, tap to stop', k => `Press ${k} twice, speak, then press it once.`, 'u10 d4 u4 d4 W60 d4 u14'],
  double_hold: ['Tap, then hold while you speak', k => `Press ${k}, then press and hold it while you speak.`, 'u10 d4 u6 D64 u16'],
}
const board = $$('.board .key'), pressLine = $('.press'), how = $('.how')
const picked = new Set(['right ⌘'])
let trigger = 'hold_tap'

function keyName() {
  const has = [...board].map(b => b.dataset.key).filter(k => picked.has(k))
  if (!has.includes('Space')) return has.join(' + ')
  const signs = new Set(has.filter(k => k !== 'Space').map(k => k.at(-1)))
  return [...'⌃⌥⌘'].filter(s => signs.has(s)).join('') + 'Space'
}

function describe() {
  const name = keyName()
  for (const b of board) {
    b.classList.toggle('down', picked.has(b.dataset.key))
    b.setAttribute('aria-pressed', picked.has(b.dataset.key))
  }
  how.textContent = !name ? 'Press at least one key.' : name === 'Space' ? 'Space needs a second key, such as ⌥.' : triggers[trigger][1](name)
}

function drawPress() {
  const w = pressLine.clientWidth, h = pressLine.clientHeight, up = h * 0.3, down = h * 0.68
  const plan = triggers[trigger][2].split(' ').map(p => [p[0], +p.slice(1)])
  const total = plan.reduce((sum, p) => sum + p[1], 0)
  let d = '', y = up, swell = 0
  for (let x = 0; x <= w; x += 2) {
    let at = x / w * total, i = 0
    while (i < plan.length - 1 && at > plan[i][1]) at -= plan[i++][1]
    const kind = plan[i][0]
    y += ((kind === 'd' || kind === 'D' ? down : up) - y) * 0.2
    swell += ((kind === 'D' || kind === 'W' ? 1 : 0) - swell) * 0.06
    d += (x ? 'L' : 'M') + x + ' ' + (y + swell * (0.35 + 0.65 * loud(x / 260 + 3)) * h * 0.27 * Math.sin(x * 0.12)).toFixed(1)
  }
  $('path', pressLine).setAttribute('d', d)
}

for (const b of board) {
  b.onclick = () => {
    const k = b.dataset.key
    if (!picked.delete(k)) {
      if (k === 'Space') picked.delete('fn')
      if (k === 'fn') picked.delete('Space')
      picked.add(k)
    }
    describe()
  }
}
const lit = (e, on) => { const b = board.find(b => b.dataset.code === e.code); b?.classList.toggle('down', on || picked.has(b.dataset.key)) }
addEventListener('keydown', e => lit(e, true))
addEventListener('keyup', e => lit(e, false))
addEventListener('blur', describe)
choices($('.ways .chips'), Object.entries(triggers).map(([id, t]) => [id, t[0]]), trigger, id => {
  trigger = id
  describe()
  drawPress()
})

/* Colours, the app's own six. */
const colours = { blood: ['Blood', '#dc2626'], amber: ['Amber', '#b45309'], forest: ['Forest', '#15803d'], ocean: ['Ocean', '#2563eb'], violet: ['Violet', '#7c3aed'], graphite: ['Graphite', '#52525b'] }
const shot = $('.look img')
const swatches = choices($('.swatches'), Object.entries(colours).map(([id, c]) => [id, c[0]]), 'blood', id => {
  root.style.setProperty('--c', colours[id][1])
  $('meta[name=theme-color]').content = colours[id][1]
  const src = `site/${id}.webp`
  if (!shot.src.endsWith(src)) shot.src = src
})
for (const b of swatches) {
  b.style.setProperty('--s', colours[b.dataset.id][1])
  b.onpointerenter = () => { new Image().src = `site/${b.dataset.id}.webp` }
}

/* One line, from the key in the demo to the last button, drawn as you scroll. */
const line = $('.line path')
let drawing
function layLine() {
  const box = e => {
    const r = e.getBoundingClientRect()
    return { x: r.left, y: r.top + scrollY, w: r.width, h: r.height }
  }
  const k = box(talk), points = [[k.x + k.w / 2, k.y + k.h - 12], [k.x + k.w / 2, k.y + k.h + (small.matches ? 14 : 46)]]
  if (small.matches) points.push([document.body.clientWidth * 0.975, k.y + k.h + 92])
  for (const s of $$('[data-line]')) {
    const b = box(s), wide = document.body.clientWidth
    if (gutters.matches) {
      const x = wide * (s.dataset.side === 'left' ? 0.016 : 0.984), gap = parseFloat(getComputedStyle(s).paddingTop) * 0.8
      points.push([x, b.y + gap], [x, b.y + b.h - gap])
      continue
    }
    for (const p of s.dataset.line.split(' ')) {
      const [x, y] = p.split(',')
      points.push([wide * x / 100, b.y + b.h * y / 100])
    }
  }
  const end = box($('.end img'))
  points.push([end.x + end.w / 2, end.y + 20])
  let d = `M${points[0]}`
  const slope = points.map(([x, y], i) => {
    const [px, py] = points[i - 1] || [x, y - 1], [nx, ny] = points[i + 1] || [x, y + 1]
    const before = (x - px) / (y - py), after = (nx - x) / (ny - y)
    return before * after <= 0 ? 0 : 2 * before * after / (before + after)
  })
  for (let i = 1; i < points.length; i++) {
    const [ax, ay] = points[i - 1], [bx, by] = points[i], third = (by - ay) / 2.4
    d += `C${ax + slope[i - 1] * third} ${ay + third} ${bx - slope[i] * third} ${by - third} ${bx} ${by}`
  }
  line.setAttribute('d', d)
  drawing?.cancel()
  if (still.matches || !window.ScrollTimeline) return
  const length = line.getTotalLength(), tall = document.body.scrollHeight - innerHeight, frames = []
  line.style.strokeDasharray = length
  let at = 0
  for (let i = 0; i <= 80; i++) {
    const tip = i / 80 * tall + innerHeight * (0.86 + 0.14 * i / 80)
    while (at < length && line.getPointAtLength(at).y < tip) at += 12
    frames.push({ strokeDashoffset: Math.max(0, length - at), offset: i / 80 })
  }
  drawing = line.animate(frames, { timeline: new ScrollTimeline({ source: root }), fill: 'both' })
}

let queued = 0
const layAll = () => { cancelAnimationFrame(queued); queued = requestAnimationFrame(() => { layLine(); drawPress(); if (!frame) drawVoice(0) }) }
new ResizeObserver(layAll).observe(document.body)
document.fonts.ready.then(layAll)

new IntersectionObserver(([e], self) => {
  if (!e.isIntersecting) return
  pressLine.classList.add('draw')
  self.disconnect()
}, { threshold: 0.45 }).observe($('.ways'))
