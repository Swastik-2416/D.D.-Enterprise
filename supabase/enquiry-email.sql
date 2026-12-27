-- Verify ddpaver.co.in in Resend, then store a sending-only API key in
-- Supabase Vault as resend_api_key. Run this file in the SQL Editor.
begin;
create extension if not exists pg_net;

create or replace function public.notify_enquiry_admin()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  api_key text;
  request_id bigint;
begin
  select decrypted_secret into strict api_key
  from vault.decrypted_secrets where name = 'resend_api_key';

  -- pg_net sends the request only after the enquiry transaction commits.
  select net.http_post(
    url := 'https://api.resend.com/emails',
    headers := jsonb_build_object(
      'Authorization', 'Bearer ' || api_key,
      'Content-Type', 'application/json',
      'Idempotency-Key', 'ddpaver-enquiry-' || new.id
    ),
    body := jsonb_build_object(
      'from', 'DDPAVER <enquiries@ddpaver.co.in>',
      'to', jsonb_build_array('info@ddenterprisepaverblock.co.in'),
      'subject', 'DDPAVER callback request #' || new.id,
      'text', concat_ws(chr(10),
        'Name: ' || new.name,
        'Mobile: ' || new.phone,
        'Email: ' || nullif(new.email, ''),
        'Location: ' || new.city,
        'Product: ' || new.type,
        'Notes: ' || new.message
      )
    ),
    timeout_milliseconds := 10000
  ) into request_id;
  raise log 'Enquiry % queued as pg_net request %', new.id, request_id;
  return new;
exception when others then
  -- Keep the dashboard record if email setup or queueing fails.
  raise warning 'Could not queue email for enquiry % (SQLSTATE %)', new.id, sqlstate;
  return new;
end;
$$;

revoke all on function public.notify_enquiry_admin() from public, anon, authenticated;
create or replace trigger enquiry_email
after insert on public.project_requests
for each row execute function public.notify_enquiry_admin();
commit;
