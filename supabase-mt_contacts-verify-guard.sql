-- Documentation-only commit, 2026-12-18 daily audit. admin.html's setVerified() (the
-- Verify/Unverify action in the admin panel) does a plain .from("mt_contacts").update(...)
-- relying entirely on RLS, and no .sql file in this repo ever committed the real policy
-- or guard trigger protecting it -- flagged "unverified from source" by the audit.
--
-- Pulled live via `supabase db query --linked` against wrzpgultvahxbrgooibn and confirmed
-- a non-admin cannot self-verify: mt_contacts_upd's RLS only scopes which ROW a caller can
-- touch (own row or admin), and a BEFORE UPDATE trigger separately guards the
-- mobile_verified COLUMN specifically, requiring mt_is_admin(auth.uid()) for any change to
-- it -- same two-layer pattern documented in postgres_rls_gotchas #15. Both already live and
-- correct (built 2026-09-30); this commit changes nothing, it just gives this repo a
-- matching source-of-truth so the audit stops re-flagging it as unverified.

-- RLS policy on mt_contacts (row-level: which rows a caller may UPDATE)
alter policy mt_contacts_upd on mt_contacts
  using ((user_id = auth.uid()) or mt_is_admin(auth.uid()))
  with check ((user_id = auth.uid()) or mt_is_admin(auth.uid()));

-- Column-level guard: even on a row the caller may otherwise update (their own row),
-- only an admin may change mobile_verified specifically.
create or replace function mt_contacts_verify_guard()
returns trigger
language plpgsql security definer
set search_path = public
as $$
begin
  if new.mobile_verified is distinct from old.mobile_verified
     and not mt_is_admin(auth.uid()) then
    raise exception 'Only an admin can change verification status';
  end if;
  return new;
end;
$$;

drop trigger if exists mt_contacts_verify_guard_trigger on mt_contacts;
create trigger mt_contacts_verify_guard_trigger before update on mt_contacts
for each row execute function mt_contacts_verify_guard();
