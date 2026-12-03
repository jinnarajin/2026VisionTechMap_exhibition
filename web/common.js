// 두 페이지(index.html, admin/index.html)가 함께 쓰는 설정, 프로젝트 목록, 저장소

// ───────── 설정: 여기만 고치면 됩니다 ─────────
const EVENT = { title: 'SPATIAL COMPUTING & IoT EXHIBITION', date: '12.03 THURSDAY 14:30-16:30', place: 'NURI-LAB' };
// 시간표: 전시 시간(14:30~16:30)을 5분 칸으로 나눕니다. 모든 프로젝트가 같은 칸을 씁니다.
// 체험이 5분보다 긴 프로젝트는 예약 한 건이 두 칸을 차지합니다 (아래 PROJECTS 의 cells).
const CELL = 5;
const SLOTS = Array.from({ length: (16 * 60 + 30 - (14 * 60 + 30)) / CELL }, (_, i) => {
  const m = 14 * 60 + 30 + i * CELL;   // 자정부터 센 분
  return `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
});
console.assert(SLOTS.length === 24 && SLOTS[0] === '14:30' && SLOTS.at(-1) === '16:25', 'SLOTS');
// 예약을 받기 시작하는 시각. supabase.sql 의 opens_at() 과 같은 값으로 맞춥니다.
// 화면은 이 값으로 안내만 하고, 실제로 막는 것은 서버입니다(기기 시계를 바꿔도 예약되지 않습니다).
const OPENS_AT = new Date('2026-12-03T14:00:00+09:00');
const OPENS_LABEL = '12월 3일 14:00';
const CAPACITY = 1; // 한 프로젝트의 한 칸에 받을 수 있는 인원. supabase.sql 의 capacity() 와 같은 값으로 맞춥니다.

// Supabase 대시보드 → Project Settings → API 에서 복사합니다.
// 키는 "공개(anon / publishable)" 키만 넣습니다. service_role(secret) 키는 절대 넣지 마세요.
const SUPABASE_URL = 'https://frloopyuvgpwrphjqqpv.supabase.co';
const SUPABASE_KEY = 'sb_publishable_cpG6ASsoYKMpSlnpGfezCg_DkSv4UNW'; // 공개 키: 브라우저에 노출되어도 되는 키입니다

// cells: 예약 한 건이 차지하는 5분 칸 수 (supabase 의 teams.minutes = cells × 5 와 맞춥니다). takes: 화면에 보여 주는 체험 시간.
// c: 패널 바탕색, art: 그 위에 올리는 도형(SVG, 100×100 좌표).
// bg: 사진을 자르지 않고 전체를 보여 줄 때 남는 자리를 채우는 색 (bg2 는 img2 용). 없으면 사진이 자리를 꽉 채웁니다.
// imgM: 모바일 화면에서 대신 쓰는 사진 (세로로 긴 사진).
// pos: 사진이 잘릴 때 어느 쪽을 보여 줄지 (예: 'left'). 없으면 가운데.
// 사진이 생기면 img: 'img/파일이름.jpg' 를 추가하세요. img 가 있으면 도형 대신 사진을 꽉 채워 보여줍니다.
const PROJECTS = [
  { id: 'window', img: 'img/window.webp', imgM: 'img/window-m.webp', pos: 'right', name: 'Would You?', tag: '마음속 이야기를 우주에 들려주세요.',
    team: ['빅토리아', '엘레나', '클레어'], vp: true, cells: 2, takes: '약 10분', c: '#2456C8',
    art: '<path d="M24 96V40a26 26 0 0 1 52 0v56z" fill="#FFD9A0"/><path d="M50 14v82M24 56h52" stroke="#2456C8" stroke-width="2.5"/>',
    desc: ['‘Would You?’는 “네 이야기를 들려줄래?”라는 초대이자, 한국어로 소리 내면 ‘우주’를 떠올리게 하는 이름이다. 사용자는 우주 한가운데 놓인 작은 공간에서 마음속 고민을 털어놓는다. 세로 창은 내면에서 넓은 우주로 시선을 이어준다.',
           '어떤 이야기가 놓일지 알 수 없지만, 이곳은 답을 서두르거나 옳고 그름을 판단하지 않는다. 개인의 이야기는 작은 빛의 흔적으로 창 너머에 남고, 여러 사람의 흔적은 하나의 우주를 이룬다. 각자의 말은 저마다의 모습으로 머물고, 그저 꺼내놓는 것만으로도 마음을 잠시 내려놓을 자리가 생긴다.',
           '‘Would You?’는 묻는다. 마음속에만 두었던 이야기를, 이 넓은 우주에 들려줄 수 있겠느냐고'] },
  { id: 'yacht', img: 'img/yacht.webp', pos: '94%', name: 'Yacht Dice', tag: 'TabletopKit으로 만든 Vision Pro 요트다이스',
    team: ['으노', '카린', '헨젤'], vp: true, cells: 2, takes: '약 10분', c: '#0E6B4A',
    art: '<g transform="rotate(-12 50 50)"><rect x="16" y="16" width="68" height="68" rx="13" fill="#fff"/><g fill="#0E6B4A"><circle cx="33" cy="33" r="6.5"/><circle cx="67" cy="33" r="6.5"/><circle cx="50" cy="50" r="6.5"/><circle cx="33" cy="67" r="6.5"/><circle cx="67" cy="67" r="6.5"/></g></g>',
    desc: ['TabletopKit을 사용한 Vision Pro용 요트다이스 게임입니다. 가상의 테이블과 점수판을 설치하고 주사위 5개를 불러옵니다.',
           '무작위로 나오는 주사위 숫자에 따라 기록할 수 있는 점수를 점수판에 보여줍니다. 원하는 점수를 선택한 뒤 다시 주사위를 굴릴 수 있고, 주사위를 고정시켜 다음 굴림과 조합할 수도 있습니다.',
           '재굴림은 총 2번. 가장 높은 점수를 받는 사람이 승리합니다.'] },
  { id: 'planetarium', img: 'img/planetarium.webp', name: 'Planetarium : 별무리', tag: '손짓에 흩어지고 모여드는 별들 사이에서 나만의 별을 띄우는 플라네타리움',
    team: ['실라'], vp: true, cells: 1, takes: '약 5분', c: '#0C2F3F',
    art: '<g fill="none" stroke="#F1E3B0" stroke-width=".7"><circle cx="50" cy="50" r="46"/><circle cx="50" cy="50" r="32"/><circle cx="50" cy="50" r="18"/></g><g fill="#F1E3B0"><circle cx="50" cy="50" r="6"/><circle cx="82.5" cy="17.5" r="3.4"/><circle cx="18" cy="50" r="2.4"/><circle cx="59" cy="65.6" r="1.8"/></g>',
    desc: ['손짓에 흩어지고 모여드는 별들 사이에서 나만의 별을 만들어 띄우는 Apple Vision Pro 인터랙티브 플라네타리움.'] },
  { id: 'pale-blue-dot', img: 'img/pale-blue-dot.webp', name: '창백한 푸른 점', tag: '에서 우리를 바라보면',
    team: ['비비', '목련'], vp: true, cells: 2, takes: '약 7분', c: '#000000',
    art: '<path d="M60 0h11L51 100H40z" fill="#C9A27A" opacity=".3"/><circle cx="56" cy="52" r="1.7" fill="#9CC4EA"/>',
    desc: ['창백한 푸른 점을 모티브로 하는 Apple Vision Pro 몰입형 전시(Full Space)입니다.'] },
  { id: 'safedial-saber', img: 'img/safedial.webp', img2: 'img/saber.webp', bg: '#D7DFE6', bg2: '#151F2C', ink: 'swap', name: 'SafeDial & Saber Duel', tag: '아이폰으로 느끼는 소리와 진동',
    team: ['카를', '비케이'], vp: false, cells: 1, takes: '1~3분', c: '#D7261E',
    art: '<circle cx="50" cy="52" r="44" fill="#000"/><circle cx="50" cy="52" r="37" fill="none" stroke="#fff" stroke-width="6" stroke-dasharray="1 4.812"/><circle cx="50" cy="52" r="19" fill="#D7261E"/><path d="M50 0l5 9H45z" fill="#fff"/>',
    desc: ['Safe Dial: iPhone을 앞뒤로 움직여 공간 속에 놓인 금고 다이얼을 찾습니다. 다이얼을 돌릴 때 들리는 눈금 소리와 손끝에 전해지는 진동을 단서로 잠금을 하나씩 풉니다. 메모를 넣은 금고를 직접 만들어 친구에게 보낼 수도 있습니다.',
           'Saber Duel: iPhone을 광선검 손잡이처럼 쥐고 중앙 버튼을 눌러 점화합니다. 휘두르는 움직임에 따라 소리와 진동이 달라집니다. 두 사람이 가까이에서 각자의 iPhone으로 앱을 열면 서로 연결되고, 두 사람의 스윙 타이밍과 거리에 따라 격돌음과 진동이 울립니다.'] },
  { id: 'wakppu', img: 'img/wakppu.webp', bg: '#F4DB79', ink: 'dark', name: '왁뿌볼 뿌시기', tag: 'Hand Tracking으로 뿌시는 왁뿌볼',
    team: ['린', '제제', '아해'], vp: true, cells: 1, takes: '약 5분', c: '#E8356F',
    art: '<circle cx="50" cy="50" r="43" fill="#FFE14D"/><path d="M52 7l-7 22 13 10-11 15 9 14-5 24" fill="none" stroke="#E8356F" stroke-width="2.6" stroke-linejoin="round"/>',
    desc: ['Hand Tracking을 사용해 왁뿌볼을 손으로 직접 뿌시는 게임입니다.'] },
  { id: 'garden', img: 'img/garden.webp', name: 'Maison Botanique', tag: 'Holiday 시즌을 맞아 꾸며진 가상의 실내 정원',
    team: ['로렌'], vp: true, cells: 2, takes: '5~10분', c: '#6B2D8F',
    art: '<g fill="#FFB7D5">' + [0, 60, 120, 180, 240, 300].map(a => `<ellipse cx="50" cy="26" rx="13" ry="23" transform="rotate(${a} 50 50)"/>`).join('') + '</g><circle cx="50" cy="50" r="10" fill="#FFE14D"/>',
    desc: ['Holiday 시즌을 맞아 꾸며진 가상의 실내 정원입니다. 방문객은 온실 곳곳을 둘러보고, 크리스마스 트리를 꾸미거나 가상 눈을 내리며 특별한 분위기를 즐깁니다.'] },
];

// p 프로젝트를 SLOTS[i] 에 시작하면 남는 자리. 그 예약이 차지할 칸들 가운데 가장 많이 찬 칸이 기준입니다.
// 체험이 전시 종료를 넘겨 시작할 수 없는 칸이면 null. (taken 은 칸별로 이미 찬 인원: { '14:30': 2, ... })
const seatsLeft = (taken, p, i) => i + p.cells > SLOTS.length ? null
  : CAPACITY - Math.max(...SLOTS.slice(i, i + p.cells).map(s => taken[s] || 0));
console.assert(seatsLeft({ '14:35': CAPACITY }, { cells: 2 }, 0) === 0 && seatsLeft({ '14:35': CAPACITY }, { cells: 1 }, 0) === CAPACITY
            && seatsLeft({ '14:35': 1 }, { cells: 2 }, 1) === CAPACITY - 1 && seatsLeft({}, { cells: 2 }, SLOTS.length - 1) === null, 'seatsLeft');

// ───────── 저장소 ─────────
// 화면은 store 의 다섯 가지 동작만 씁니다: counts(찬 인원) / reserve(예약) / mine(내 예약) / list(팀 목록) / setStatus(상태 변경)

// 실제 저장소: supabase.sql 에서 만든 함수를 호출합니다. 자리 확인과 팀 암호 검사는 서버가 합니다.
const rpc = async (fn, args) => {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, {
    method: 'POST',
    headers: { apikey: SUPABASE_KEY, Authorization: `Bearer ${SUPABASE_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify(args),
  });
  const text = await res.text();
  const data = text ? JSON.parse(text) : null;
  if (!res.ok) throw Object.assign(new Error(data?.message || res.statusText), { detail: data?.details });
  return data;
};
const remote = {
  counts: async pid => Object.fromEntries((await rpc('slot_counts', { p_project: pid })).map(r => [r.slot, r.taken])),
  reserve: r => rpc('reserve', { p_project: r.project, p_slot: r.slot, p_name: r.name, p_phone: r.phone, p_people: r.people }),
  list: (pid, code) => rpc('team_reservations', { p_project: pid, p_code: code }),
  mine: (name, phone) => rpc('my_reservations', { p_name: name, p_phone: phone }),
  setStatus: (pid, code, id, status) => rpc('set_status', { p_project: pid, p_code: code, p_id: id, p_status: status }),
};

// ponytail: 위 SUPABASE_URL 이 비어 있을 때만 쓰는 개발용 저장소입니다.
// 예약이 "이 브라우저"에만 남고 팀 암호도 없으니, 이 상태로 공개하면 안 됩니다.
const load = () => { try { return JSON.parse(localStorage.getItem('rsv')) || []; } catch { return []; } };
const save = all => localStorage.setItem('rsv', JSON.stringify(all));
// 예약 한 건이 차지하는 칸들, 그리고 칸별 찬 인원(취소되지 않은 예약의 인원 합)
const cellsOf = r => SLOTS.slice(SLOTS.indexOf(r.slot), SLOTS.indexOf(r.slot) + PROJECTS.find(p => p.id === r.project).cells);
const tally = rows => rows.filter(r => r.status !== '취소')
  .reduce((t, r) => (cellsOf(r).forEach(s => t[s] = (t[s] || 0) + r.people), t), {});
console.assert(JSON.stringify(tally([{ project: 'window', slot: '14:30', people: 1, status: '대기' }, { project: 'window', slot: '14:35', people: 1, status: '취소' },
                                     { project: 'planetarium', slot: '14:35', people: 2, status: '확정' }])) === '{"14:30":1,"14:35":3}', 'tally');
const local = {
  counts: async pid => tally(load().filter(r => r.project === pid)),
  reserve: async r => {
    if (Date.now() < OPENS_AT) throw new Error('NOT_OPEN');
    const same = (await local.mine(r.name, r.phone)).find(x => x.status !== '취소' && cellsOf(x).some(s => cellsOf(r).includes(s)));
    if (same) throw Object.assign(new Error('DUPLICATE'), { detail: same.project });
    const left = seatsLeft(await local.counts(r.project), PROJECTS.find(p => p.id === r.project), SLOTS.indexOf(r.slot));
    if (left === null || !SLOTS.includes(r.slot)) throw new Error('BAD_SLOT');
    if (left < r.people) throw new Error('FULL');
    save([...load(), { ...r, id: crypto.randomUUID(), status: '대기' }]);
  },
  list: async pid => load().filter(r => r.project === pid).sort((a, b) => a.slot.localeCompare(b.slot)),
  mine: async (name, phone) => load().filter(r => r.name === name && r.phone.replaceAll('-', '') === phone.replaceAll('-', ''))
    .sort((a, b) => a.slot.localeCompare(b.slot)),
  setStatus: async (pid, code, id, status) => save(load().map(r => r.id === id ? { ...r, status } : r)),
};
const store = SUPABASE_URL ? remote : local;

// 서버가 돌려주는 오류 이름 → 사람이 읽는 안내
const say = e => ({
  NOT_OPEN: `예약은 ${OPENS_LABEL}부터 받습니다.`,
  FULL: '방금 그 시간이 찼습니다. 다른 시간을 고르세요.',
  DUPLICATE: `그 시간은 이미 예약한 ${PROJECTS.find(p => p.id === e.detail)?.name || '다른 프로젝트'} 체험과 겹칩니다. 다른 시간을 고르세요.`,
  BAD_SLOT: '고를 수 없는 시간입니다. 다른 시간을 고르세요.',
  BAD_PEOPLE: `한 번에 ${CAPACITY}명까지 예약할 수 있습니다.`,
  BAD_CODE: '팀 암호가 맞지 않습니다. 다시 입력하세요.',
})[e.message] || '연결하지 못했습니다. 잠시 후 다시 시도하세요.';

// ───────── 입력 검사 ─────────
// 브라우저 기본 말풍선 대신, 잘못된 칸 바로 아래에 작은 빨간 글씨로 알려 줍니다.
// 검사 규칙 자체는 HTML 의 required / pattern / min / max 를 그대로 씁니다.
const whyInvalid = el => {
  const missing = el.validity.valueMissing;
  if (el.name === 'name')   return '이름을 입력하세요.';
  if (el.name === 'phone')  return missing ? '연락처를 입력하세요.' : '연락처는 숫자와 - 만 써서 9~13자로 입력하세요.';
  if (el.name === 'slot')   return '시간을 고르세요.';
  if (el.name === 'people') return `인원은 1명부터 ${CAPACITY}명까지 입력하세요.`;
  if (el.name === 'agree')  return '동의해야 예약할 수 있습니다.';
  if (el.name === 'code')   return '팀 암호를 입력하세요.';
  return '이 칸을 확인하세요.';
};
function validate(form) {
  form.querySelectorAll('.err').forEach(e => e.remove());
  const seen = new Set();   // 시간 선택처럼 같은 이름의 칸이 여러 개면 안내는 한 번만
  const bad = [...form.elements].filter(el => el.willValidate && !el.validity.valid && !seen.has(el.name) && seen.add(el.name));
  for (const el of bad) {
    const note = Object.assign(document.createElement('small'), { className: 'err', textContent: whyInvalid(el) });
    note.setAttribute('role', 'alert');
    const box = el.closest('fieldset') || el.closest('label');
    box.matches('.check') ? box.after(note) : box.append(note);
    // 고치기 시작하면 안내를 지웁니다
    form.addEventListener(el.type === 'radio' || el.type === 'checkbox' ? 'change' : 'input', () => note.remove(), { once: true });
  }
  bad[0]?.focus();
  return !bad.length;
}

const esc = s => String(s).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);
const $ = id => document.getElementById(id);
// 헤더에 넣는 일정과 장소. 한 줄에 다 안 들어가면 장소가 쪼개지지 않고 통째로 아랫줄로 내려갑니다 (모양은 common.css 의 .when)
const WHEN = `<span class="when"><span>${esc(EVENT.date)}</span><span>${esc(EVENT.place)}</span></span>`;
