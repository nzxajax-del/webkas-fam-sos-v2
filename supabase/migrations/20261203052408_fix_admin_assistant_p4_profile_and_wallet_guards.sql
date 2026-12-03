-- Fix Admin Assistant P4 access at the member-profile and wallet trigger boundary.
-- Keep all protected-admin and self-protection rules unchanged.
CREATE OR REPLACE FUNCTION private.guard_admin_role_boundaries()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_actor_role text;
BEGIN
  SELECT p.role INTO v_actor_role
  FROM public.member_profiles p
  WHERE p.id = v_actor AND p.status = 'active';

  IF TG_OP = 'DELETE' THEN
    IF OLD.id = '82eee324-6549-4f74-9723-75ad33aa3cdb'::uuid THEN
      RAISE EXCEPTION 'Akun Admin Master dilindungi dan tidak dapat dihapus' USING errcode='42501';
    END IF;
    IF OLD.role IN ('admin','admin_assistant') AND NOT coalesce(private.is_admin_master(),false) THEN
      RAISE EXCEPTION 'Hanya Admin Master yang dapat menghapus atau memberhentikan admin' USING errcode='42501';
    END IF;
    IF v_actor_role = 'admin_assistant'
       AND (OLD.role <> 'member' OR coalesce(OLD.rank_code, '') NOT IN ('P1','P2','P3','P4')) THEN
      RAISE EXCEPTION 'Admin Assistant hanya dapat menghapus anggota P1–P4' USING errcode='42501';
    END IF;
    RETURN OLD;
  END IF;

  IF OLD.id = '82eee324-6549-4f74-9723-75ad33aa3cdb'::uuid THEN
    IF NEW.role <> 'admin' OR NEW.status <> 'active' THEN
      RAISE EXCEPTION 'Status dan jabatan Admin Master tidak dapat diubah' USING errcode='42501';
    END IF;
  END IF;

  IF v_actor_role = 'admin_assistant'
     AND OLD.id = v_actor
     AND OLD.role = 'admin_assistant'
     AND NEW.role = OLD.role
     AND NEW.status = OLD.status
     AND NEW.rank_code IS NOT DISTINCT FROM OLD.rank_code
     AND (to_jsonb(NEW) - 'display_name' - 'profile_photo_path' - 'updated_at')
         = (to_jsonb(OLD) - 'display_name' - 'profile_photo_path' - 'updated_at') THEN
    RETURN NEW;
  END IF;

  IF (NEW.role IS DISTINCT FROM OLD.role) AND NOT coalesce(private.is_admin_master(),false) THEN
    RAISE EXCEPTION 'Hanya Admin Master yang dapat mengubah jabatan admin' USING errcode='42501';
  END IF;

  IF OLD.role IN ('admin','admin_assistant') AND OLD.id <> '82eee324-6549-4f74-9723-75ad33aa3cdb'::uuid
     AND NOT coalesce(private.is_admin_master(),false) THEN
    RAISE EXCEPTION 'Akun admin hanya dapat diubah oleh Admin Master' USING errcode='42501';
  END IF;

  IF v_actor_role = 'admin_assistant' THEN
    IF OLD.role <> 'member' OR coalesce(OLD.rank_code, '') NOT IN ('P1','P2','P3','P4') THEN
      RAISE EXCEPTION 'Admin Assistant hanya dapat mengelola pangkat P1–P4' USING errcode='42501';
    END IF;
    IF coalesce(NEW.rank_code, '') NOT IN ('P1','P2','P3','P4') THEN
      RAISE EXCEPTION 'Admin Assistant hanya dapat menetapkan pangkat P1–P4' USING errcode='42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION private.guard_wallet_admin_boundaries()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog'
AS $function$
DECLARE
  v_actor_role text;
  v_target public.member_profiles%rowtype;
  v_target_id uuid;
BEGIN
  v_target_id := CASE WHEN TG_OP = 'DELETE' THEN OLD.member_id ELSE NEW.member_id END;

  SELECT p.role INTO v_actor_role
  FROM public.member_profiles p
  WHERE p.id = auth.uid() AND p.status = 'active';

  IF v_actor_role = 'admin_assistant' THEN
    SELECT * INTO v_target
    FROM public.member_profiles p
    WHERE p.id = v_target_id;

    IF TG_OP = 'DELETE' THEN
      IF NOT FOUND OR v_target.role <> 'member'
         OR coalesce(v_target.rank_code, '') NOT IN ('P1','P2','P3','P4') THEN
        RAISE EXCEPTION 'Admin Assistant hanya dapat menghapus dompet anggota P1–P4'
          USING errcode = '42501';
      END IF;
    ELSE
      IF NOT FOUND OR v_target.role <> 'member' OR v_target.status <> 'active'
         OR coalesce(v_target.rank_code, '') NOT IN ('P1','P2','P3','P4') THEN
        RAISE EXCEPTION 'Admin Assistant hanya dapat mengelola dompet anggota P1–P4'
          USING errcode = '42501';
      END IF;
    END IF;
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  ELSE
    RETURN NEW;
  END IF;
END;
$function$;
