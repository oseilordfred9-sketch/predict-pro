-- Run this entire file in Supabase SQL Editor.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
 id uuid primary key references auth.users(id) on delete cascade,
 full_name text,
 role text not null default 'member' check (role in ('member','admin')),
 credits integer not null default 0 check (credits >= 0),
 sportybet_reference text,
 created_at timestamptz not null default now()
);
create table if not exists public.purchases (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 package_code text not null check(package_code in ('regular','silver','gold')),
 amount_kobo integer not null check(amount_kobo > 0),
 credits integer not null check(credits > 0),
 reference text not null unique,
 status text not null default 'pending' check(status in ('pending','paid','failed')),
 paystack_access_code text,
 paid_at timestamptz,
 created_at timestamptz not null default now()
);
create table if not exists public.predictions (
 id uuid primary key default gen_random_uuid(),
 game text not null check(game in ('Mines','Instant Virtuals','Flip the Coin')),
 title text not null,
 content text not null,
 status text not null default 'draft' check(status in ('draft','published')),
 created_at timestamptz not null default now()
);
create table if not exists public.prediction_contents (
 prediction_id uuid primary key references public.predictions(id) on delete cascade,
 content text not null
);
-- Keep the full selection in a separate table so normal prediction cards expose only metadata.
create table if not exists public.prediction_unlocks (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references auth.users(id) on delete cascade,
 prediction_id uuid not null references public.predictions(id) on delete cascade,
 unlocked_at timestamptz not null default now(),
 expires_at timestamptz not null default (now()+interval '5 minutes'),
 unique(user_id,prediction_id)
);
create index if not exists purchases_user_idx on public.purchases(user_id,created_at desc);
create index if not exists predictions_status_idx on public.predictions(status,created_at desc);
create index if not exists unlocks_user_idx on public.prediction_unlocks(user_id,unlocked_at desc);

create or replace function public.handle_new_user() returns trigger language plpgsql security definer set search_path=public as $$
begin
 insert into public.profiles(id,full_name) values(new.id,coalesce(new.raw_user_meta_data->>'full_name',''));
 return new;
end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

-- Keep prediction selections synchronized into the private content table.
create or replace function public.sync_prediction_content()
returns trigger language plpgsql security definer set search_path=public as $$
begin
 insert into public.prediction_contents(prediction_id,content)
 values(new.id,new.content)
 on conflict(prediction_id) do update set content=excluded.content;
 return new;
end; $$;
drop trigger if exists prediction_content_sync on public.predictions;
create trigger prediction_content_sync after insert or update of content on public.predictions
for each row execute function public.sync_prediction_content();

-- Only service role should call this from the verified Paystack webhook.
create or replace function public.fulfill_paystack_purchase(p_reference text,p_amount_kobo integer,p_currency text)
returns void language plpgsql security definer set search_path=public as $$
declare p public.purchases%rowtype;
begin
 select * into p from public.purchases where reference=p_reference for update;
 if not found then raise exception 'Unknown purchase reference'; end if;
 if p.amount_kobo<>p_amount_kobo or p_currency<>'GHS' then raise exception 'Payment amount/currency mismatch'; end if;
 if p.status='paid' then return; end if;
 update public.purchases set status='paid',paid_at=now() where id=p.id;
 update public.profiles set credits=credits+p.credits where id=p.user_id;
end; $$;

-- Atomically spend one credit and create a five-minute private unlock.
create or replace function public.unlock_prediction(p_prediction_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare uid uuid:=auth.uid(); pred public.predictions%rowtype; unlock public.prediction_unlocks%rowtype;
begin
 if uid is null then raise exception 'Sign in required'; end if;
 select * into pred from public.predictions where id=p_prediction_id and status='published';
 if not found then raise exception 'Prediction is unavailable'; end if;
 if exists(select 1 from public.prediction_unlocks where user_id=uid and prediction_id=p_prediction_id) then
   raise exception 'You have already unlocked this prediction';
 end if;
 update public.profiles set credits=credits-1 where id=uid and credits>0;
 if not found then raise exception 'Not enough credits'; end if;
 insert into public.prediction_unlocks(user_id,prediction_id) values(uid,p_prediction_id) returning * into unlock;
 return jsonb_build_object('id',unlock.id,'expires_at',unlock.expires_at,'title',pred.title,
   'content',(select c.content from public.prediction_contents c where c.prediction_id=p_prediction_id),'game',pred.game);
end; $$;

alter table public.profiles enable row level security;
alter table public.purchases enable row level security;
alter table public.predictions enable row level security;
alter table public.prediction_unlocks enable row level security;
alter table public.prediction_contents enable row level security;

create policy "read own profile" on public.profiles for select to authenticated using(id=auth.uid());
-- Profile fields are changed through a narrowly scoped RPC; users cannot edit role or credits.
create or replace function public.save_sportybet_reference(p_reference text) returns void
language plpgsql security definer set search_path=public as $$
begin
 if auth.uid() is null then raise exception 'Sign in required'; end if;
 update public.profiles set sportybet_reference=left(coalesce(p_reference,''),120) where id=auth.uid();
end; $$;
grant execute on function public.save_sportybet_reference(text) to authenticated;
create policy "read own purchases" on public.purchases for select to authenticated using(user_id=auth.uid());
create policy "members see published prediction cards" on public.predictions for select to authenticated using(status='published' or exists(select 1 from public.profiles where id=auth.uid() and role='admin'));
create policy "admins insert predictions" on public.predictions for insert to authenticated with check(exists(select 1 from public.profiles where id=auth.uid() and role='admin'));
create policy "admins update predictions" on public.predictions for update to authenticated using(exists(select 1 from public.profiles where id=auth.uid() and role='admin')) with check(exists(select 1 from public.profiles where id=auth.uid() and role='admin'));
create policy "admins delete predictions" on public.predictions for delete to authenticated using(exists(select 1 from public.profiles where id=auth.uid() and role='admin'));
create policy "read own unlocks" on public.prediction_unlocks for select to authenticated using(user_id=auth.uid());
create policy "admins manage prediction content" on public.prediction_contents for all to authenticated
 using(exists(select 1 from public.profiles where id=auth.uid() and role='admin'))
 with check(exists(select 1 from public.profiles where id=auth.uid() and role='admin'));
create policy "buyers read unlocked prediction content" on public.prediction_contents for select to authenticated
 using(exists(select 1 from public.prediction_unlocks u where u.prediction_id=prediction_contents.prediction_id and u.user_id=auth.uid() and u.expires_at>now()));

revoke all on function public.fulfill_paystack_purchase(text,integer,text) from public,anon,authenticated;
grant execute on function public.fulfill_paystack_purchase(text,integer,text) to service_role;
grant execute on function public.unlock_prediction(uuid) to authenticated;

-- Explicitly prevent browser clients from changing protected profile/payment fields.
revoke update on public.profiles from anon, authenticated;
grant update(sportybet_reference) on public.profiles to authenticated;


-- Expose only prediction-card metadata to browser clients; selections stay private.
revoke select on public.predictions from anon, authenticated;
grant select (id,game,title,status,created_at) on public.predictions to authenticated;
grant insert (game,title,content,status) on public.predictions to authenticated;
grant update (game,title,content,status) on public.predictions to authenticated;
grant delete on public.predictions to authenticated;
grant select on public.prediction_contents, public.prediction_unlocks, public.profiles, public.purchases to authenticated;
