-- Access-rule tests for documents and forms sent to clients.
-- Runs after rls_test.sql and reuses its people and deals:
--   team1 (team), alice + carol (clients on d1), bob (client on d2).

\set ON_ERROR_STOP on
reset role;
reset request.jwt.claim.sub;

-- ---------- team sends things ----------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
insert into public.client_forms (id, deal_id, item_id, kind, title, storage_path, file_name, is_fillable, fields, prefill) values
  ('f0000000-0000-4000-8000-000000000001', 'd1', 'r1', 'form', 'Purchase application',
   'client-shares/d1/f0000000-0000-4000-8000-000000000001/application.pdf', 'application.pdf', true,
   '[{"name":"ssn","label":"Social Security number","type":"text"}]', '{"address":"123 Third Avenue"}'),
  ('f0000000-0000-4000-8000-000000000002', 'd1', null, 'document', 'House rules',
   'client-shares/d1/f0000000-0000-4000-8000-000000000002/house-rules.pdf', 'house-rules.pdf', false, '[]', '{}'),
  ('f0000000-0000-4000-8000-000000000003', 'd2', null, 'form', 'Bob''s lease application',
   'client-shares/d2/f0000000-0000-4000-8000-000000000003/lease.pdf', 'lease.pdf', true, '[]', '{}');
insert into public.client_form_recipients (form_id, user_id) values
  ('f0000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-0000000000a1'),  -- application: alice only
  ('f0000000-0000-4000-8000-000000000002', '00000000-0000-0000-0000-0000000000a1'),  -- house rules: alice and carol
  ('f0000000-0000-4000-8000-000000000002', '00000000-0000-0000-0000-0000000000c1'),
  ('f0000000-0000-4000-8000-000000000003', '00000000-0000-0000-0000-0000000000b1');
insert into storage.objects (bucket_id, name) values
  ('documents', 'client-shares/d1/f0000000-0000-4000-8000-000000000001/application.pdf'),
  ('documents', 'client-shares/d1/f0000000-0000-4000-8000-000000000002/house-rules.pdf'),
  ('documents', 'client-shares/d2/f0000000-0000-4000-8000-000000000003/lease.pdf'),
  ('documents', 'client-shares/d1/f0000000-0000-4000-8000-000000000009/not-shared.pdf');
select id as bob_upload from public.client_uploads where file_name = 'bob.pdf' \gset
do $$ begin raise notice 'ok   team can send forms and documents to chosen clients'; end $$;

select pg_temp.must_fail($$insert into public.client_forms (deal_id, title, storage_path, file_name) values ('d1', 'x', 'client-uploads/d1/x.pdf', 'x.pdf')$$,
  'a form whose file is outside client-shares/<deal>/<form id>/');

-- ---------- ALICE ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
do $$
declare n int;
begin
  select count(*) into n from public.client_forms;  if n <> 2 then raise exception 'FAIL: alice should see 2 items (got %)', n; end if;
  select count(*) into n from storage.objects where name like 'client-shares/%';
  if n <> 2 then raise exception 'FAIL: alice should see the 2 shared files (got %)', n; end if;
  raise notice 'ok   alice sees the 2 items sent to her and their files, nothing else';
  insert into public.client_form_responses (form_id, answers) values ('f0000000-0000-4000-8000-000000000001', '{"ssn":"123-45-6789"}');
  update public.client_form_responses set answers = '{"ssn":"123-45-6780"}', submitted_at = now() where form_id = 'f0000000-0000-4000-8000-000000000001';
  get diagnostics n = row_count; if n <> 1 then raise exception 'FAIL: alice could not update her answers'; end if;
  raise notice 'ok   alice can save and submit her answers';
end $$;
select pg_temp.must_fail($$insert into public.client_form_responses (form_id, answers) values ('f0000000-0000-4000-8000-000000000003', '{}')$$, 'alice answering bob''s form');
select pg_temp.must_fail($$insert into public.client_form_responses (form_id, user_id, answers) values ('f0000000-0000-4000-8000-000000000002', '00000000-0000-0000-0000-0000000000c1', '{}')$$, 'alice answering in carol''s name');
select pg_temp.must_fail($$insert into public.client_form_recipients (form_id, user_id) values ('f0000000-0000-4000-8000-000000000003', auth.uid())$$, 'alice adding herself to bob''s form');
select pg_temp.must_fail($$update public.client_form_responses set user_id = '00000000-0000-0000-0000-0000000000c1'$$, 'alice moving her answers to carol');
select pg_temp.must_fail(format('update public.client_form_responses set upload_id = %L', :'bob_upload'), 'alice linking bob''s upload to her answers');
do $$
declare n int;
begin
  update public.client_forms set title = 'x';
  get diagnostics n = row_count; if n <> 0 then raise exception 'FAIL: alice changed a form'; end if;
end $$;

-- ---------- CAROL (same deal, only got the house rules) ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
do $$
declare n int;
begin
  select count(*) into n from public.client_forms;           if n <> 1 then raise exception 'FAIL: carol should see only the house rules (got %)', n; end if;
  select count(*) into n from public.client_form_responses;  if n <> 0 then raise exception 'FAIL: carol saw alice''s answers'; end if;
  select count(*) into n from public.client_form_recipients; if n <> 1 then raise exception 'FAIL: carol saw other recipients (got %)', n; end if;
  select count(*) into n from storage.objects where name like 'client-shares/%';
  if n <> 1 then raise exception 'FAIL: carol should see only the house rules file (got %)', n; end if;
  raise notice 'ok   carol (same deal) sees only what was sent to her, and none of alice''s answers';
end $$;
select pg_temp.must_fail($$insert into public.client_form_responses (form_id, answers) values ('f0000000-0000-4000-8000-000000000001', '{}')$$, 'carol answering a form not sent to her');

-- ---------- BOB ----------
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000b1';
do $$
declare n int;
begin
  select count(*) into n from public.client_forms; if n <> 1 then raise exception 'FAIL: bob should see 1 form'; end if;
  select count(*) into n from storage.objects where name like 'client-shares/d1/%'; if n <> 0 then raise exception 'FAIL: bob saw deal 1 files'; end if;
  raise notice 'ok   bob sees only his own form';
end $$;

-- ---------- signed out ----------
reset request.jwt.claim.sub;
set role anon;
select pg_temp.must_fail($$select count(*) from public.client_forms$$, 'signed-out visitor reading forms');
select pg_temp.must_fail($$select count(*) from public.client_form_responses$$, 'signed-out visitor reading answers');

-- ---------- TEAM sees answers; completing / withdrawing locks things ----------
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-00000000000a';
do $$
declare n int;
begin
  select count(*) into n from public.client_form_responses; if n <> 1 then raise exception 'FAIL: team should see alice''s answers'; end if;
  update public.client_forms set status = 'completed' where id = 'f0000000-0000-4000-8000-000000000001';
  update public.client_forms set status = 'withdrawn' where id = 'f0000000-0000-4000-8000-000000000002';
  raise notice 'ok   team sees answers and can complete or withdraw items';
end $$;

set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
do $$
declare n int;
begin
  update public.client_form_responses set answers = '{"ssn":"changed"}';
  get diagnostics n = row_count; if n <> 0 then raise exception 'FAIL: alice edited answers after the form was completed'; end if;
  select count(*) into n from public.client_forms where status = 'withdrawn'; if n <> 0 then raise exception 'FAIL: alice still sees a withdrawn item'; end if;
  select count(*) into n from storage.objects where name like '%house-rules%'; if n <> 0 then raise exception 'FAIL: alice can still open a withdrawn file'; end if;
  raise notice 'ok   completed forms are locked; withdrawn items and their files disappear';
end $$;

reset role;
\echo ALL FORM ACCESS-RULE TESTS PASSED
