-- Vision TechMap 2026 예약 저장소
-- Supabase 대시보드 → SQL Editor 에 통째로 붙여넣고 한 번 실행합니다.
--
-- 구조: 테이블은 바깥에서 직접 읽고 쓸 수 없게 잠그고(RLS, 정책 없음),
--       아래 함수 5개로만 드나듭니다. 그래서 방문객은 남의 연락처를 볼 수 없고,
--       팀원은 팀 암호가 맞아야 자기 팀 예약만 볼 수 있습니다.

create extension if not exists pgcrypto with schema extensions;

-- 한 프로젝트의 한 시간대에 받을 인원. common.js 의 CAPACITY 와 같은 값으로 맞춥니다.
create function capacity() returns int language sql immutable set search_path = '' as 'select 1';

create table teams (
  project   text primary key,          -- common.js 의 PROJECTS id 와 같아야 합니다
  code_hash text not null,             -- 팀 암호는 원문이 아니라 해시로만 저장합니다
  -- 예약 한 건이 차지하는 시간(분). 시간표는 모두 5분 칸이고, 10 이면 두 칸을 차지합니다.
  -- common.js 의 PROJECTS[].cells × 5 와 같은 값으로 맞춥니다.
  minutes   int  not null default 10 check (minutes in (5, 10, 15, 20))
);

create table reservations (
  id         uuid primary key default gen_random_uuid(),
  project    text not null references teams (project),
  slot       text not null check (slot ~ '^\d\d:\d\d$'),
  name       text not null check (char_length(name) between 1 and 20),
  phone      text not null check (phone ~ '^[0-9-]{9,13}$'),
  people     int  not null check (people >= 1),
  status     text not null default '대기' check (status in ('대기', '확정', '취소')),
  created_at timestamptz not null default now()
);

alter table teams        enable row level security;
alter table reservations enable row level security;
-- 정책을 하나도 만들지 않습니다 = 공개 키로는 두 테이블에 직접 접근할 수 없습니다.

-- '14:30' → 870 (자정부터 센 분)
create function slot_min(p_slot text) returns int language sql immutable set search_path = '' as
  $$ select split_part(p_slot, ':', 1)::int * 60 + split_part(p_slot, ':', 2)::int $$;

-- ① 누구나: 5분 칸마다 이미 찬 인원 (이름·연락처는 내보내지 않습니다). 두 칸짜리 예약은 두 칸 모두에 더해집니다.
create function slot_counts(p_project text)
returns table (slot text, taken int)
language sql security definer set search_path = public as $$
  select lpad((c / 60)::text, 2, '0') || ':' || lpad((c % 60)::text, 2, '0'), sum(r.people)::int
  from reservations r
  join teams tm on tm.project = r.project
  cross join lateral generate_series(slot_min(r.slot), slot_min(r.slot) + tm.minutes - 5, 5) as c
  where r.project = p_project and r.status <> '취소'
  group by c
$$;

-- 예약을 받기 시작하는 시각 (한국 시간). common.js 의 OPENS_AT 과 같은 값으로 맞춥니다.
-- 바꾸려면: create or replace function opens_at() ... 로 이 함수만 다시 만들면 됩니다.
create function opens_at() returns timestamptz language sql immutable set search_path = '' as $$ select timestamptz '2026-12-03 14:00:00+09' $$;

-- ② 누구나: 예약하기. 시각 확인, 겹침 확인, 자리 확인, 저장을 한 번에 처리해서 동시에 눌러도 규칙이 깨지지 않습니다.
create function reserve(p_project text, p_slot text, p_name text, p_phone text, p_people int)
returns void
language plpgsql security definer set search_path = public as $$
declare
  taken int;
  other text;
  mins  int;                      -- 이 프로젝트의 예약 한 건이 차지하는 시간(분)
  t     int;                      -- 고른 시작 시각 (자정부터 센 분)
  day_start constant int := 14 * 60 + 30;   -- 전시 시작 14:30
  day_end   constant int := 16 * 60 + 30;   -- 전시 종료 16:30
begin
  -- 예약 오픈 전에는 받지 않습니다. 시각은 서버 시계로 판단하므로 기기 시계를 바꿔도 소용없습니다.
  if now() < opens_at() then
    raise exception 'NOT_OPEN';
  end if;
  if p_people is null or p_people < 1 or p_people > capacity() then
    raise exception 'BAD_PEOPLE';
  end if;
  -- 고른 시각이 시간표에 있는 5분 칸이고, 체험이 전시 종료 전에 끝나는지 확인합니다
  select minutes into mins from teams where project = p_project;
  if mins is null or p_slot !~ '^\d\d:\d\d$' then
    raise exception 'BAD_SLOT';
  end if;
  t := slot_min(p_slot);
  if t < day_start or t + mins > day_end or (t - day_start) % 5 <> 0 then
    raise exception 'BAD_SLOT';
  end if;
  -- 줄 세우기 두 번. 항상 "사람 → 프로젝트" 순서로 잡아서 서로 기다리다 멈추는 일(교착)이 없게 합니다.
  -- ① 같은 사람의 예약끼리: 서로 다른 프로젝트에 동시에 넣어도 겹침 검사를 빠져나가지 못하게
  perform pg_advisory_xact_lock(hashtext('person ' || btrim(p_name) || ' ' || replace(btrim(p_phone), '-', '')));
  -- ② 같은 프로젝트의 예약끼리: 두 칸짜리 예약이 이웃 칸과 겹치므로 시간대가 아니라 프로젝트 단위로 줄을 세웁니다
  perform pg_advisory_xact_lock(hashtext('project ' || p_project));
  -- 같은 사람(이름 + 연락처)의 다른 예약과 체험 시간이 겹치면 거절합니다.
  -- [시작, 시작 + 차지하는 시간) 구간이 겹치는지를 봅니다. 한 사람은 한 번에 한 곳만 갈 수 있습니다.
  select r.project into other
  from reservations r join teams tm on tm.project = r.project
  where r.status <> '취소'
    and r.name = btrim(p_name)
    and replace(r.phone, '-', '') = replace(btrim(p_phone), '-', '')
    and slot_min(r.slot) < t + mins
    and slot_min(r.slot) + tm.minutes > t
  limit 1;
  if other is not null then
    raise exception 'DUPLICATE' using detail = other;
  end if;
  -- 이 예약이 차지할 칸들 가운데 가장 많이 찬 칸을 기준으로 정원을 확인합니다
  select coalesce(max(occ), 0) into taken
  from (
    select (select coalesce(sum(r.people), 0) from reservations r
            where r.project = p_project and r.status <> '취소'
              and slot_min(r.slot) <= c and slot_min(r.slot) + mins > c) as occ
    from generate_series(t, t + mins - 5, 5) as c
  ) cells;
  if taken + p_people > capacity() then
    raise exception 'FULL';
  end if;
  insert into reservations (project, slot, name, phone, people)
  values (p_project, p_slot, btrim(p_name), btrim(p_phone), p_people);
end
$$;

-- 팀 암호 확인 (아래 ③④ 안에서만 씁니다)
-- ponytail: 틀리면 1초 쉬는 것이 무차별 대입 방어의 전부입니다. 암호는 12자 이상으로 정하세요.
create function check_code(p_project text, p_code text)
returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not exists (select 1 from teams
                 where project = p_project and code_hash = crypt(p_code, code_hash)) then
    perform pg_sleep(1);
    raise exception 'BAD_CODE';
  end if;
end
$$;

-- ③ 팀원: 우리 팀 예약 목록
create function team_reservations(p_project text, p_code text)
returns setof reservations
language plpgsql security definer set search_path = public as $$
begin
  perform check_code(p_project, p_code);
  return query select * from reservations where project = p_project order by slot, created_at;
end
$$;

-- ④ 팀원: 예약 상태 바꾸기 (대기 / 확정 / 취소)
create function set_status(p_project text, p_code text, p_id uuid, p_status text)
returns void
language plpgsql security definer set search_path = public as $$
begin
  perform check_code(p_project, p_code);
  update reservations set status = p_status where id = p_id and project = p_project;
end
$$;

-- ⑤ 예약한 사람: 이름과 연락처가 둘 다 맞는 예약만 보기 (연락처의 - 는 있어도 없어도 됩니다)
create function my_reservations(p_name text, p_phone text)
returns table (project text, slot text, people int, status text)
language sql security definer set search_path = public as $$
  select r.project, r.slot, r.people, r.status
  from reservations r
  where r.name = btrim(p_name)
    and replace(r.phone, '-', '') = replace(btrim(p_phone), '-', '')
  order by r.slot, r.created_at
$$;

-- 함수는 기본적으로 누구나 실행할 수 있게 만들어지므로, 먼저 다 거두고 필요한 것만 공개 키(anon)에 줍니다.
revoke execute on function check_code(text, text), opens_at(), slot_min(text) from public, anon, authenticated;
revoke execute on function slot_counts(text), reserve(text, text, text, text, int),
                           team_reservations(text, text), set_status(text, text, uuid, text),
                           my_reservations(text, text) from public, authenticated;
grant  execute on function slot_counts(text), reserve(text, text, text, text, int),
                           team_reservations(text, text), set_status(text, text, uuid, text),
                           my_reservations(text, text) to anon;

-- ─────────────────────────────────────────────────────────────
-- 팀 암호 등록: 아래 '여기에-…' 를 각 팀의 실제 암호로 바꿔서 실행하세요.
-- 실제 암호를 넣은 채로 이 파일을 git 에 올리지 마세요. SQL Editor 에서만 고쳐 실행합니다.
-- 암호를 바꾸려면: update teams set code_hash = extensions.crypt('새암호', extensions.gen_salt('bf')) where project = 'window';
insert into teams (project, minutes, code_hash) values
  ('window',         10, extensions.crypt('여기에-창문팀-암호',       extensions.gen_salt('bf'))),
  ('yacht',          10, extensions.crypt('여기에-요트팀-암호',       extensions.gen_salt('bf'))),
  ('planetarium',     5, extensions.crypt('여기에-플라네타리움-암호', extensions.gen_salt('bf'))),
  ('pale-blue-dot',  10, extensions.crypt('여기에-푸른점팀-암호',     extensions.gen_salt('bf'))),
  ('safedial-saber',  5, extensions.crypt('여기에-자물쇠팀-암호',     extensions.gen_salt('bf'))),
  ('wakppu',          5, extensions.crypt('여기에-왁뿌볼팀-암호',     extensions.gen_salt('bf'))),
  ('garden',         10, extensions.crypt('여기에-정원팀-암호',       extensions.gen_salt('bf')));

-- 전시가 끝나면 개인정보를 지웁니다:  truncate reservations;
