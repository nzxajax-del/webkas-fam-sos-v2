-- Restrict Admin Assistant permanent deletion to P1-P4 at the database boundary.
-- Preserve the live production actor lock, role check, audit attribution and financial archive.
CREATE OR REPLACE FUNCTION public.admin_delete_member_without_financial_history(p_member_id uuid, p_confirmation_username text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  actor public.member_profiles%rowtype;
  target public.member_profiles%rowtype;
  wallet_snapshot jsonb;
  transactions_snapshot jsonb;
  payments_snapshot jsonb;
  dues_snapshot jsonb;
  payment_proof_paths text[];
  financial_snapshot jsonb;
  v_actor uuid := auth.uid();
BEGIN
  SELECT * INTO actor
  FROM public.member_profiles
  WHERE id = v_actor AND status = 'active'
  FOR SHARE;

  IF NOT FOUND OR actor.role NOT IN ('admin', 'admin_assistant') THEN
    RAISE EXCEPTION 'Developer atau Admin Assistant aktif diperlukan' USING errcode = '42501';
  END IF;

  IF p_member_id IS NULL OR p_member_id = v_actor THEN
    RAISE EXCEPTION 'Tidak dapat menghapus akun sendiri' USING errcode = '42501';
  END IF;

  SELECT * INTO target
  FROM public.member_profiles
  WHERE id = p_member_id
  FOR UPDATE;

  IF NOT FOUND OR target.role <> 'member' THEN
    RAISE EXCEPTION 'Akun anggota tidak ditemukan' USING errcode = 'P0002';
  END IF;

  IF actor.role = 'admin_assistant'
     AND coalesce(target.rank_code, '') NOT IN ('P1', 'P2', 'P3', 'P4') THEN
    RAISE EXCEPTION 'Admin Assistant hanya boleh menghapus anggota berpangkat P1 sampai P4' USING errcode = '42501';
  END IF;

  IF lower(btrim(coalesce(p_confirmation_username, ''))) <> lower(target.login_username) THEN
    RAISE EXCEPTION 'Konfirmasi username tidak cocok';
  END IF;

  SELECT to_jsonb(w) INTO wallet_snapshot
  FROM public.member_wallets w WHERE w.member_id = p_member_id;

  SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.created_at), '[]'::jsonb)
  INTO transactions_snapshot
  FROM public.wallet_transactions t WHERE t.member_id = p_member_id;

  SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.created_at), '[]'::jsonb),
         coalesce(array_agg(p.proof_path) FILTER (
           WHERE p.proof_path IS NOT NULL
             AND btrim(p.proof_path) <> ''
             AND p.proof_storage_source = 'current'
         ), array[]::text[])
  INTO payments_snapshot, payment_proof_paths
  FROM public.payment_submissions p WHERE p.member_id = p_member_id;

  SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.due_date), '[]'::jsonb)
  INTO dues_snapshot
  FROM public.daily_dues_log d WHERE d.member_id = p_member_id;

  financial_snapshot := jsonb_build_object(
    'archive_version', 1,
    'archived_at', now(),
    'member', jsonb_build_object(
      'id', target.id,
      'username', target.login_username,
      'display_name', target.display_name,
      'status', target.status,
      'role', target.role,
      'rank_code', target.rank_code,
      'created_at', target.created_at,
      'profile_photo_path', target.profile_photo_path,
      'registration_proof_path', target.registration_proof_path,
      'registration_proof_source', target.registration_proof_source
    ),
    'wallet', coalesce(wallet_snapshot, '{}'::jsonb),
    'wallet_transactions', transactions_snapshot,
    'payment_submissions', payments_snapshot,
    'daily_dues_log', dues_snapshot
  );

  INSERT INTO public.admin_audit_log (
    admin_id, action, target_type, target_id, details
  )
  VALUES (
    v_actor,
    'member_permanently_deleted',
    'member',
    p_member_id::text,
    jsonb_build_object(
      'username', target.login_username,
      'display_name', target.display_name,
      'status', target.status,
      'rank_code', target.rank_code,
      'actor_role', actor.role,
      'reason', 'Permanent deletion requested by authorized Developer/Admin Assistant; financial history archived before account removal',
      'financial_history_archived', true,
      'financial_snapshot', financial_snapshot
    )
  );

  DELETE FROM public.daily_dues_log WHERE member_id = p_member_id;
  DELETE FROM public.payment_submissions WHERE member_id = p_member_id;
  DELETE FROM public.wallet_transactions WHERE member_id = p_member_id;
  DELETE FROM auth.users WHERE id = p_member_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Auth account could not be deleted';
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'deleted_member_id', p_member_id,
    'financial_history_archived', true,
    'payment_proof_paths', to_jsonb(coalesce(payment_proof_paths, array[]::text[])),
    'profile_photo_path', target.profile_photo_path,
    'registration_proof_path', target.registration_proof_path,
    'registration_proof_source', target.registration_proof_source
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_delete_member_without_financial_history(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_delete_member_without_financial_history(uuid,text) TO authenticated;
