-- Daily audit 2026-11-27: accepting/declining an interest (via
-- browse.html, interests.html, or profile-view.html - all 3 funnel
-- through the same mt_interests UPDATE + this BEFORE UPDATE trigger)
-- never told the SENDER what happened. They'd only find out by
-- checking back in the app themselves. Adds an email via the shared
-- telegram-notify relay's sendEmail action (same pattern already used
-- on sportbook/derasar-boli/giftcoupon/kidhar-app) at the exact point
-- the existing code already knows the transition is genuinely valid
-- and final - after every permission raise() above, in the same
-- branch that already sets locked_until/responded_at. Placed here
-- (not earlier) deliberately: pg_net's http_post queues the request
-- for an async background worker outside this transaction, so calling
-- it any earlier risks sending an email for a transition that then
-- gets rejected and rolled back.
--
-- Every existing line of this function is unchanged below; only the
-- two net.http_post blocks are new, per this repo's add-only SQL rule.

CREATE OR REPLACE FUNCTION public.mt_interest_after_update()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  mths int;
  v_sender_email text;
  v_receiver_name text;
begin
  if new.status <> old.status then
    if new.status = 'accepted' and old.status = 'pending' then
      if auth.uid() <> old.receiver_id then
        raise exception 'Only the receiver can accept an interest';
      end if;
    elsif new.status = 'declined' and old.status = 'pending' then
      if auth.uid() <> old.receiver_id then
        raise exception 'Only the receiver can decline an interest';
      end if;
    elsif new.status = 'withdrawn' and old.status = 'pending' then
      if auth.uid() <> old.sender_id then
        raise exception 'Only the sender can withdraw an interest';
      end if;
    else
      raise exception 'Invalid status change';
    end if;
  end if;

  if new.status = 'declined' and old.status <> 'declined' then
    select coalesce(value::int, 6) into mths from mt_settings where key = 'decline_lock_months';
    new.locked_until := now() + (mths || ' months')::interval;
    new.responded_at := now();

    select u.email::text, p.full_name into v_sender_email, v_receiver_name
    from auth.users u, mt_profiles p
    where u.id = new.sender_id and p.user_id = new.receiver_id;

    if v_sender_email is not null then
      perform net.http_post(
        url := 'https://telegram-notify.unigoods2026.workers.dev/',
        headers := '{"Content-Type":"application/json"}'::jsonb,
        body := jsonb_build_object(
          'action','sendEmail','to',v_sender_email,'subject','Update on your Jain Vivah interest',
          'html','<p>'||coalesce(v_receiver_name,'This member')||' has declined your interest on Jain Vivah.</p><p>You can browse other profiles any time.</p>'
        )
      );
    end if;
  elsif new.status = 'accepted' and old.status <> 'accepted' then
    new.responded_at := now();

    select u.email::text, p.full_name into v_sender_email, v_receiver_name
    from auth.users u, mt_profiles p
    where u.id = new.sender_id and p.user_id = new.receiver_id;

    if v_sender_email is not null then
      perform net.http_post(
        url := 'https://telegram-notify.unigoods2026.workers.dev/',
        headers := '{"Content-Type":"application/json"}'::jsonb,
        body := jsonb_build_object(
          'action','sendEmail','to',v_sender_email,'subject','Great news on your Jain Vivah interest!',
          'html','<p>'||coalesce(v_receiver_name,'This member')||' has accepted your interest on Jain Vivah.</p><p>Log in to see their contact details.</p>'
        )
      );
    end if;
  end if;
  return new;
end
$function$;
