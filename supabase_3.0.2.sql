-- ============================================================
-- Увернись 3.0.2 · дополнительные SQL-команды для Supabase
-- Выполнять в SQL Editor существующего проекта (БАЗУ НЕ СОЗДАВАТЬ ЗАНОВО)
-- Проект: https://hiztcdgjoklvtffydhel.supabase.co
-- Проверено по реальной схеме: rooms, room_players, room_messages,
-- leaderboard, player_achievements, player_profiles
-- ============================================================

-- 1. Расширение для генерации кодов комнат
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 2. Дополнительные колонки (только ADD COLUMN IF NOT EXISTS, таблицы не пересоздаются)
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS code text UNIQUE;
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS bots integer NOT NULL DEFAULT 0;
ALTER TABLE public.rooms ADD COLUMN IF NOT EXISTS round_no integer NOT NULL DEFAULT 0;
ALTER TABLE public.room_messages ADD COLUMN IF NOT EXISTS nickname text;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS coins integer NOT NULL DEFAULT 0;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS owned integer[] NOT NULL DEFAULT ARRAY[0];
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS stats jsonb NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS day jsonb NOT NULL DEFAULT '{}'::jsonb;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS arena integer NOT NULL DEFAULT 0;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS theme text NOT NULL DEFAULT '0';
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS best_classic integer NOT NULL DEFAULT 0;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS best_endless integer NOT NULL DEFAULT 0;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS best_chameleon integer NOT NULL DEFAULT 0;
ALTER TABLE public.player_profiles ADD COLUMN IF NOT EXISTS updated_at timestamptz NOT NULL DEFAULT now();

-- Уникальные ключи для безопасных UPSERT (если их ещё нет в существующей схеме)
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.player_profiles'::regclass
     AND conkey = ARRAY[(SELECT attnum FROM pg_attribute WHERE attrelid = 'public.player_profiles'::regclass AND attname = 'user_id')]
     AND contype IN ('p','u')) THEN
    ALTER TABLE public.player_profiles ADD CONSTRAINT player_profiles_user_id_key UNIQUE (user_id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.room_players'::regclass
     AND contype IN ('p','u') AND conkey = ARRAY[
       (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.room_players'::regclass AND attname = 'room_id'),
       (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.room_players'::regclass AND attname = 'user_id')]) THEN
    ALTER TABLE public.room_players ADD CONSTRAINT room_players_room_user_key UNIQUE (room_id, user_id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.player_achievements'::regclass
     AND contype IN ('p','u') AND conkey = ARRAY[
       (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.player_achievements'::regclass AND attname = 'user_id'),
       (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.player_achievements'::regclass AND attname = 'achievement_id')]) THEN
    ALTER TABLE public.player_achievements ADD CONSTRAINT player_achievements_user_ach_key UNIQUE (user_id, achievement_id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid = 'public.leaderboard'::regclass
     AND contype IN ('p','u') AND conkey = ARRAY[
       (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.leaderboard'::regclass AND attname = 'user_id'),
       (SELECT attnum FROM pg_attribute WHERE attrelid = 'public.leaderboard'::regclass AND attname = 'mode')]) THEN
    ALTER TABLE public.leaderboard ADD CONSTRAINT leaderboard_user_mode_key UNIQUE (user_id, mode);
  END IF;
END $$;

-- Разрешаем все три режима и статусы лобби (старые CHECK-ограничения не мешали бы Хамелеону)
DO $$
DECLARE c record;
BEGIN
  FOR c IN SELECT conname, conrelid FROM pg_constraint
    WHERE contype = 'c' AND conrelid IN ('public.rooms'::regclass, 'public.leaderboard'::regclass)
      AND (pg_get_constraintdef(oid) ILIKE '%status%' OR pg_get_constraintdef(oid) ILIKE '%mode%')
  LOOP
    EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', c.conrelid::regclass, c.conname);
  END LOOP;
  ALTER TABLE public.rooms ADD CONSTRAINT rooms_mode_chk CHECK (mode IN ('classic','endless','chameleon'));
  ALTER TABLE public.rooms ADD CONSTRAINT rooms_status_chk CHECK (status IN ('waiting','playing','finished','completed','closed'));
  ALTER TABLE public.leaderboard ADD CONSTRAINT leaderboard_mode_chk CHECK (mode IN ('classic','endless','chameleon'));
END $$;

-- Коды для уже существующих комнат
UPDATE public.rooms SET code = upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6))
WHERE code IS NULL;

-- Вспомогательная таблица для ограничения частоты запросов (античит)
CREATE TABLE IF NOT EXISTS public.uv_rate_limits (
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  action text NOT NULL,
  last_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, action)
);
ALTER TABLE public.uv_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.uv_rate_limits FROM anon, authenticated;

-- Индексы
CREATE INDEX IF NOT EXISTS idx_rooms_status ON public.rooms (status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_room_players_room ON public.room_players (room_id);
CREATE INDEX IF NOT EXISTS idx_room_messages_room ON public.room_messages (room_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_leaderboard_mode_score ON public.leaderboard (mode, score DESC);

-- ============================================================
-- 3. Права доступа и RLS
-- Клиент читает только через SELECT, все записи — через RPC ниже.
-- ============================================================
REVOKE ALL ON public.rooms, public.room_players, public.room_messages,
  public.leaderboard, public.player_achievements, public.player_profiles FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.rooms, public.room_players, public.room_messages,
  public.leaderboard, public.player_achievements, public.player_profiles FROM authenticated;
GRANT SELECT ON public.rooms, public.room_players, public.room_messages,
  public.leaderboard, public.player_achievements, public.player_profiles TO authenticated;

ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_players ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leaderboard ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.player_achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.player_profiles ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.rooms REPLICA IDENTITY FULL;
ALTER TABLE public.room_players REPLICA IDENTITY FULL;
ALTER TABLE public.room_messages REPLICA IDENTITY FULL;

DROP POLICY IF EXISTS uv_rooms_read ON public.rooms;
CREATE POLICY uv_rooms_read ON public.rooms FOR SELECT TO authenticated
USING (status = 'waiting' OR host_id = auth.uid() OR EXISTS (
  SELECT 1 FROM public.room_players rp WHERE rp.room_id = rooms.id AND rp.user_id = auth.uid()));

DROP POLICY IF EXISTS uv_room_players_read ON public.room_players;
CREATE POLICY uv_room_players_read ON public.room_players FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.rooms r WHERE r.id = room_players.room_id AND
  (r.status = 'waiting' OR r.host_id = auth.uid())) OR EXISTS (
  SELECT 1 FROM public.room_players mine WHERE mine.room_id = room_players.room_id AND mine.user_id = auth.uid()));

DROP POLICY IF EXISTS uv_room_messages_read ON public.room_messages;
CREATE POLICY uv_room_messages_read ON public.room_messages FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.room_players mine
  WHERE mine.room_id = room_messages.room_id AND mine.user_id = auth.uid()));

DROP POLICY IF EXISTS uv_leaderboard_read ON public.leaderboard;
CREATE POLICY uv_leaderboard_read ON public.leaderboard FOR SELECT TO authenticated USING (true);

DROP POLICY IF EXISTS uv_achievements_read ON public.player_achievements;
CREATE POLICY uv_achievements_read ON public.player_achievements FOR SELECT TO authenticated
USING (user_id = auth.uid());

DROP POLICY IF EXISTS uv_profiles_read ON public.player_profiles;
CREATE POLICY uv_profiles_read ON public.player_profiles FOR SELECT TO authenticated
USING (user_id = auth.uid());

-- ============================================================
-- 4. Realtime: добавляем существующие таблицы в публикацию
-- ============================================================
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['rooms','room_players','room_messages','leaderboard'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = t) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t);
    END IF;
  END LOOP;
END $$;

-- ============================================================
-- 5. Вспомогательные функции безопасности
-- ============================================================
CREATE OR REPLACE FUNCTION public.uv_rate_ok(p_action text, p_interval interval)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); last_at timestamptz;
BEGIN
  IF uid IS NULL THEN RETURN false; END IF;
  SELECT rl.last_at INTO last_at FROM public.uv_rate_limits rl
    WHERE rl.user_id = uid AND rl.action = p_action;
  IF last_at IS NOT NULL AND now() - last_at < p_interval THEN RETURN false; END IF;
  INSERT INTO public.uv_rate_limits (user_id, action, last_at) VALUES (uid, p_action, now())
  ON CONFLICT (user_id, action) DO UPDATE SET last_at = now();
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION public.uv_room_member(p_room uuid)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.room_players rp
    WHERE rp.room_id = p_room AND rp.user_id = auth.uid());
$$;

CREATE OR REPLACE FUNCTION public.uv_room_host(p_room uuid)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (SELECT 1 FROM public.rooms r
    WHERE r.id = p_room AND r.host_id = auth.uid());
$$;

-- Внутренняя проверка и запись рекорда (вызывается RPC ниже)
CREATE OR REPLACE FUNCTION public.uv_record_score(p_uid uuid, p_mode text, p_score integer, p_level integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE cur bigint;
BEGIN
  IF p_uid IS NULL OR p_mode NOT IN ('classic','endless','chameleon') THEN RETURN; END IF;
  IF p_score < 0 OR p_score > 2000000 OR p_level < 0 OR p_level > 10000 THEN RETURN; END IF;

  SELECT score INTO cur FROM public.leaderboard WHERE user_id = p_uid AND mode = p_mode;
  IF cur IS NULL THEN
    INSERT INTO public.leaderboard (user_id, nickname, mode, score, level, updated_at)
    SELECT p_uid, COALESCE(p.nickname, 'Игрок'), p_mode, p_score, p_level, now()
    FROM public.player_profiles p WHERE p.user_id = p_uid;
    IF NOT FOUND THEN
      INSERT INTO public.leaderboard (user_id, nickname, mode, score, level, updated_at)
      VALUES (p_uid, 'Игрок', p_mode, p_score, p_level, now());
    END IF;
  ELSIF p_score > cur THEN
    UPDATE public.leaderboard SET score = p_score, level = p_level,
      nickname = COALESCE((SELECT nickname FROM public.player_profiles WHERE user_id = p_uid), nickname),
      updated_at = now()
    WHERE user_id = p_uid AND mode = p_mode;
  END IF;

  -- Обновляем личный рекорд в профиле
  UPDATE public.player_profiles SET
    best_classic   = CASE WHEN p_mode = 'classic'   THEN GREATEST(best_classic, p_score) ELSE best_classic END,
    best_endless   = CASE WHEN p_mode = 'endless'   THEN GREATEST(best_endless, p_score) ELSE best_endless END,
    best_chameleon = CASE WHEN p_mode = 'chameleon' THEN GREATEST(best_chameleon, p_score) ELSE best_chameleon END,
    updated_at = now()
  WHERE user_id = p_uid;

  -- Держим ровно ТОП-100 по каждому режиму
  DELETE FROM public.leaderboard l
  WHERE l.mode = p_mode AND l.user_id NOT IN (
    SELECT user_id FROM public.leaderboard WHERE mode = p_mode ORDER BY score DESC, updated_at ASC LIMIT 100);
END $$;

-- ============================================================
-- 6. Облачный профиль, достижения и рейтинг
-- ============================================================
CREATE OR REPLACE FUNCTION public.uv_save_profile(
  p_nickname text, p_color integer, p_skin integer, p_coins integer,
  p_owned integer[], p_stats jsonb, p_day jsonb, p_arena integer, p_theme text,
  p_best_classic integer, p_best_endless integer, p_best_chameleon integer
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); old_stats jsonb; k text; v integer; merged jsonb;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Требуется авторизация'; END IF;
  IF NOT public.uv_rate_ok('profile', interval '300 milliseconds') THEN RETURN; END IF;

  SELECT stats INTO old_stats FROM public.player_profiles WHERE user_id = uid;
  merged := COALESCE(old_stats, '{}'::jsonb);
  IF jsonb_typeof(p_stats) = 'object' THEN
    FOR k, v IN SELECT key, value::text::integer FROM jsonb_each_text(p_stats)
      WHERE key IN ('stars','runs','levels','bonuses','combo','seconds','bosses','near','events')
        AND value ~ '^[0-9]{1,9}$'
    LOOP
      merged := jsonb_set(merged, ARRAY[k], to_jsonb(GREATEST(COALESCE((merged->>k)::integer, 0), v)));
    END LOOP;
  END IF;

  INSERT INTO public.player_profiles AS pf (
    user_id, nickname, color, skin, coins, owned, stats, day, arena, theme,
    best_classic, best_endless, best_chameleon, created_at, updated_at)
  VALUES (uid, left(COALESCE(nullif(trim(p_nickname), ''), 'Игрок'), 16),
    greatest(0, least(23, COALESCE(p_color, 0)))::text, greatest(0, least(199, COALESCE(p_skin, 0))),
    greatest(0, least(9999999, COALESCE(p_coins, 0))),
    (SELECT COALESCE(array_agg(DISTINCT x), ARRAY[0]) FROM unnest(COALESCE(p_owned, ARRAY[0])) x
      WHERE x BETWEEN 0 AND 199),
    merged, COALESCE(p_day, '{}'::jsonb), greatest(0, least(19, COALESCE(p_arena, 0))),
    left(COALESCE(p_theme, '0'), 24),
    greatest(0, least(2000000, COALESCE(p_best_classic, 0))),
    greatest(0, least(2000000, COALESCE(p_best_endless, 0))),
    greatest(0, least(2000000, COALESCE(p_best_chameleon, 0))),
    now(), now())
  ON CONFLICT (user_id) DO UPDATE SET
    nickname = EXCLUDED.nickname, color = EXCLUDED.color, skin = EXCLUDED.skin,
    coins = EXCLUDED.coins, owned = EXCLUDED.owned, stats = EXCLUDED.stats,
    day = EXCLUDED.day, arena = EXCLUDED.arena, theme = EXCLUDED.theme,
    best_classic = GREATEST(pf.best_classic, EXCLUDED.best_classic),
    best_endless = GREATEST(pf.best_endless, EXCLUDED.best_endless),
    best_chameleon = GREATEST(pf.best_chameleon, EXCLUDED.best_chameleon),
    updated_at = now();
END $$;

CREATE OR REPLACE FUNCTION public.uv_unlock_achievements(p_keys text[])
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); k text; n integer;
BEGIN
  IF uid IS NULL OR p_keys IS NULL THEN RETURN; END IF;
  FOREACH k IN ARRAY p_keys LOOP
    IF k ~ '^(stars|runs|levels|bonuses|combo)_[0-9]{1,6}$' THEN
      n := split_part(k, '_', 2)::integer;
      IF (k LIKE 'stars_%' AND n <= 10000) OR (k LIKE 'runs_%' AND n <= 500)
         OR (k LIKE 'levels_%' AND n <= 1000) OR (k LIKE 'bonuses_%' AND n <= 2000)
         OR (k LIKE 'combo_%' AND n <= 30) THEN
        INSERT INTO public.player_achievements (user_id, achievement_id, unlocked_at)
        VALUES (uid, k, now()) ON CONFLICT (user_id, achievement_id) DO NOTHING;
      END IF;
    ELSIF k IN ('secret_near_10','secret_events_5','secret_bosses_10') THEN
      INSERT INTO public.player_achievements (user_id, achievement_id, unlocked_at)
      VALUES (uid, k, now()) ON CONFLICT (user_id, achievement_id) DO NOTHING;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.uv_submit_score(p_mode text, p_score integer, p_level integer)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); rank_no integer;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Требуется авторизация'; END IF;
  IF p_mode NOT IN ('classic','endless','chameleon') THEN RAISE EXCEPTION 'Неизвестный режим'; END IF;
  IF p_score IS NULL OR p_score < 0 OR p_score > 2000000 OR p_level IS NULL OR p_level < 0 OR p_level > 10000
     THEN RAISE EXCEPTION 'Некорректный результат'; END IF;
  IF NOT public.uv_rate_ok('score_' || p_mode, interval '5 seconds') THEN RETURN 0; END IF;

  PERFORM public.uv_record_score(uid, p_mode, p_score, p_level);
  SELECT count(*) + 1 INTO rank_no FROM public.leaderboard
    WHERE mode = p_mode AND score > (SELECT score FROM public.leaderboard WHERE user_id = uid AND mode = p_mode);
  RETURN rank_no;
END $$;

-- ============================================================
-- 7. Лобби: комнаты, приглашения, чат, готовность, старт, реванш
-- ============================================================
CREATE OR REPLACE FUNCTION public.uv_create_room(p_mode text, p_max_players integer)
RETURNS public.rooms LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); r public.rooms; code6 text;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Требуется авторизация'; END IF;
  IF p_mode NOT IN ('classic','endless','chameleon') THEN RAISE EXCEPTION 'Неизвестный режим'; END IF;
  IF NOT public.uv_rate_ok('create_room', interval '3 seconds') THEN RAISE EXCEPTION 'Слишком часто'; END IF;
  -- Удаляем старые заброшенные комнаты этого игрока
  DELETE FROM public.rooms WHERE host_id = uid AND status = 'waiting' AND created_at < now() - interval '2 hours';
  LOOP
    code6 := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.rooms WHERE code = code6);
  END LOOP;
  INSERT INTO public.rooms (code, host_id, mode, status, max_players, created_at)
  VALUES (code6, uid, p_mode, 'waiting', greatest(2, least(4, COALESCE(p_max_players, 4))), now())
  RETURNING * INTO r;
  INSERT INTO public.room_players (room_id, user_id, nickname, color, skin, ready, joined_at)
  VALUES (r.id, uid, COALESCE((SELECT nickname FROM public.player_profiles WHERE user_id = uid), 'Игрок'),
    COALESCE((SELECT color FROM public.player_profiles WHERE user_id = uid), 0),
    COALESCE((SELECT skin FROM public.player_profiles WHERE user_id = uid), 0),
    true, now());
  RETURN r;
END $$;

CREATE OR REPLACE FUNCTION public.uv_join_room(p_code text, p_nickname text, p_color integer, p_skin integer)
RETURNS public.rooms LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); r public.rooms; cnt integer;
BEGIN
  IF uid IS NULL THEN RAISE EXCEPTION 'Требуется авторизация'; END IF;
  SELECT * INTO r FROM public.rooms WHERE code = upper(trim(p_code)) FOR UPDATE;
  IF NOT FOUND THEN
    -- Совместимость со ссылками на комнаты без 6-значного кода
    SELECT * INTO r FROM public.rooms
      WHERE id::text = lower(trim(p_code))
         OR upper(substr(replace(id::text,'-',''),1,6)) = left(upper(trim(p_code)),6)
      FOR UPDATE;
  END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Комната не найдена'; END IF;
  IF r.status <> 'waiting' THEN RAISE EXCEPTION 'Матч уже начался'; END IF;
  SELECT count(*) INTO cnt FROM public.room_players WHERE room_id = r.id;
  IF cnt >= r.max_players THEN RAISE EXCEPTION 'Комната заполнена'; END IF;
  INSERT INTO public.room_players (room_id, user_id, nickname, color, skin, ready, joined_at)
  VALUES (r.id, uid, left(COALESCE(nullif(trim(p_nickname), ''), 'Игрок'), 16),
    greatest(0, least(23, COALESCE(p_color, 0)))::text, greatest(0, least(199, COALESCE(p_skin, 0))),
    r.host_id = uid, now())
  ON CONFLICT (room_id, user_id) DO UPDATE SET
    nickname = EXCLUDED.nickname, color = EXCLUDED.color, skin = EXCLUDED.skin;
  RETURN r;
END $$;

CREATE OR REPLACE FUNCTION public.uv_leave_room(p_room uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); next_host uuid; cnt integer;
BEGIN
  IF uid IS NULL THEN RETURN; END IF;
  DELETE FROM public.room_players WHERE room_id = p_room AND user_id = uid;
  SELECT count(*) INTO cnt FROM public.room_players WHERE room_id = p_room;
  IF cnt = 0 THEN
    DELETE FROM public.room_messages WHERE room_id = p_room;
    DELETE FROM public.rooms WHERE id = p_room;
  ELSIF EXISTS (SELECT 1 FROM public.rooms WHERE id = p_room AND host_id = uid) THEN
    SELECT user_id INTO next_host FROM public.room_players WHERE room_id = p_room ORDER BY joined_at LIMIT 1;
    UPDATE public.rooms SET host_id = next_host WHERE id = p_room;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.uv_lobby_update(
  p_room uuid, p_nickname text, p_color integer, p_skin integer, p_ready boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.uv_room_member(p_room) THEN RETURN; END IF;
  UPDATE public.room_players SET
    nickname = left(COALESCE(nullif(trim(p_nickname), ''), nickname), 16),
    color = CASE WHEN p_color IS NOT NULL THEN greatest(0, least(23, p_color))::text ELSE color END,
    skin = greatest(0, least(199, COALESCE(p_skin, skin))),
    ready = COALESCE(p_ready, ready)
  WHERE room_id = p_room AND user_id = auth.uid();
END $$;

CREATE OR REPLACE FUNCTION public.uv_room_settings(p_room uuid, p_mode text, p_max_players integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE cnt integer;
BEGIN
  IF auth.uid() IS NULL OR NOT public.uv_room_host(p_room) THEN RAISE EXCEPTION 'Только хост'; END IF;
  IF p_mode NOT IN ('classic','endless','chameleon') THEN RAISE EXCEPTION 'Неизвестный режим'; END IF;
  SELECT count(*) INTO cnt FROM public.room_players WHERE room_id = p_room;
  UPDATE public.rooms SET mode = p_mode,
    max_players = greatest(greatest(2, cnt), least(4, COALESCE(p_max_players, 4)))
  WHERE id = p_room AND status = 'waiting';
END $$;

CREATE OR REPLACE FUNCTION public.uv_room_bots(p_room uuid, p_bots integer)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.uv_room_host(p_room) THEN RETURN; END IF;
  UPDATE public.rooms SET bots = greatest(0, least(3, COALESCE(p_bots, 0))) WHERE id = p_room;
END $$;

CREATE OR REPLACE FUNCTION public.uv_send_message(p_room uuid, p_message text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.uv_room_member(p_room) THEN RETURN; END IF;
  IF p_message IS NULL OR length(trim(p_message)) = 0 THEN RETURN; END IF;
  IF NOT public.uv_rate_ok('chat', interval '900 milliseconds') THEN RETURN; END IF;
  INSERT INTO public.room_messages (room_id, user_id, nickname, message, created_at)
  VALUES (p_room, auth.uid(),
    COALESCE((SELECT nickname FROM public.room_players WHERE room_id = p_room AND user_id = auth.uid()), 'Игрок'),
    left(trim(p_message), 180), now());
END $$;

CREATE OR REPLACE FUNCTION public.uv_start_room(p_room uuid)
RETURNS public.rooms LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE r public.rooms; cnt integer;
BEGIN
  IF auth.uid() IS NULL OR NOT public.uv_room_host(p_room) THEN RAISE EXCEPTION 'Только хост может начать матч'; END IF;
  SELECT * INTO r FROM public.rooms WHERE id = p_room FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Комната не найдена'; END IF;
  SELECT count(*) INTO cnt FROM public.room_players WHERE room_id = p_room;
  IF cnt + COALESCE(r.bots, 0) < 2 THEN RAISE EXCEPTION 'Нужно минимум 2 игрока (можно добавить бота)'; END IF;
  UPDATE public.rooms SET status = 'playing', started_at = now(), round_no = round_no + 1
  WHERE id = p_room RETURNING * INTO r;
  RETURN r;
END $$;

CREATE OR REPLACE FUNCTION public.uv_rematch_room(p_room uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.uv_room_host(p_room) THEN RETURN; END IF;
  UPDATE public.rooms SET status = 'waiting', started_at = NULL WHERE id = p_room;
END $$;

CREATE OR REPLACE FUNCTION public.uv_finish_room(p_room uuid, p_results jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE uid uuid := auth.uid(); item jsonb; r record;
BEGIN
  IF uid IS NULL OR NOT public.uv_room_host(p_room) THEN RETURN; END IF;
  IF jsonb_typeof(p_results) <> 'array' OR jsonb_array_length(p_results) > 4 THEN RETURN; END IF;
  IF NOT public.uv_rate_ok('finish_' || p_room::text, interval '10 seconds') THEN RETURN; END IF;
  FOR item IN SELECT * FROM jsonb_array_elements(p_results) LOOP
    SELECT rp.user_id INTO r FROM public.room_players rp
      WHERE rp.room_id = p_room AND rp.user_id = (item->>'user_id')::uuid;
    IF FOUND THEN
      PERFORM public.uv_record_score(r.user_id, (SELECT mode FROM public.rooms WHERE id = p_room),
        least(2000000, greatest(0, COALESCE((item->>'score')::integer, 0))),
        least(10000, greatest(0, COALESCE((item->>'level')::integer, 0))));
    END IF;
  END LOOP;
  UPDATE public.rooms SET status = 'finished' WHERE id = p_room;
END $$;

-- ============================================================
-- 8. Права на выполнение RPC (только авторизованные игроки)
-- ============================================================
REVOKE ALL ON FUNCTION public.uv_rate_ok(text, interval) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.uv_room_member(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.uv_room_host(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.uv_record_score(uuid, text, integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.uv_save_profile(text,integer,integer,integer,integer[],jsonb,jsonb,integer,text,integer,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_unlock_achievements(text[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_submit_score(text,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_create_room(text,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_join_room(text,text,integer,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_leave_room(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_lobby_update(uuid,text,integer,integer,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_room_settings(uuid,text,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_room_bots(uuid,integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_send_message(uuid,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_start_room(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_rematch_room(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.uv_finish_room(uuid,jsonb) TO authenticated;

-- ============================================================
-- 9. Перенос существующих рекордов из Google Таблицы (ОДНОРАЗОВО)
-- Экспортируй текущий рейтинг из Apps Script в JSON вида:
-- [{"id":"vk12345","nick":"Вася","score":1200,"lvl":7,"endless":0}, ...]
-- и выполни INSERT через консоль (пример для одного режима):
-- ============================================================
-- INSERT INTO public.leaderboard (user_id, nickname, mode, score, level, updated_at)
-- SELECT ('00000000-0000-0000-0000-' || lpad(substr(replace(x->>'id','vk',''),1,12),12,'0'))::uuid,
--        left(COALESCE(x->>'nick','Игрок'),16), 'classic',
--        least(2000000, greatest(0,(x->>'score')::integer)),
--        least(10000, greatest(0,(x->>'lvl')::integer)), now()
-- FROM jsonb_array_elements('[{"id":"vk12345","nick":"Вася","score":1200,"lvl":7}]'::jsonb) x
-- ON CONFLICT (user_id, mode) DO UPDATE SET
--   score = GREATEST(public.leaderboard.score, EXCLUDED.score),
--   level = GREATEST(public.leaderboard.level, EXCLUDED.level);
--
-- ВАЖНО: игра продолжает параллельно писать рекорды в старый Google Apps Script,
-- поэтому существующие рекорды не теряются даже до переноса.
-- ============================================================
