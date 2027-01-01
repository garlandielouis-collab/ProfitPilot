-- ═══════════════════════════════════════════════════════════════════════════════
-- HISTORICAL DATA RECONCILIATION — Détection d'incohérences + correction sûre
--
-- Objectif : identifier, classifier et permettre la correction auditée des
-- divergences entre ventes / paiements / créances / dépenses / stock, SANS
-- supprimer ni recalculer aveuglément les données.
--
-- Composants :
--   1. fn_reconcile_business(p_business_id) : rapport de détection en lecture
--      seule, filtré par business (les politiques RLS des tables restent la
--      garde réelle pour les utilisateurs ; un contrôle d'appartenance est
--      appliqué quand auth.uid() est disponible).
--   2. reconciliation_correction_log : journal des corrections (idempotent,
--      aucun historique supprimé).
--   3. fn_reconcile_apply_stock_quantity_fix() : seule correction automatique
--      proposée, car sa valeur attendue est DÉMONTABLE (somme warehouse_stock).
--      Les autres anomalies restent en détection + correction manuelle.
--
-- Chaque contrôle est isolé par un sous-bloc EXCEPTION : un schéma/colonne
-- absent(e) sur une installation plus ancienne désactive ce contrôle plutôt
-- que d'interrompre tout le rapport.
-- ═══════════════════════════════════════════════════════════════════════════════

-- ── Journal des corrections ────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.reconciliation_correction_log (
  id              BIGSERIAL PRIMARY KEY,
  business_id     UUID NOT NULL,
  anomaly_type    TEXT NOT NULL,
  entity_table    TEXT,
  entity_id       TEXT,
  action          TEXT NOT NULL,
  before_value    TEXT,
  after_value     TEXT,
  applied_by      UUID,
  applied_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  idempotency_key TEXT NOT NULL UNIQUE,
  metadata        JSONB
);

CREATE INDEX IF NOT EXISTS idx_recon_log_biz ON public.reconciliation_correction_log(business_id, applied_at DESC);

-- ── Fonction principale de détection ──────────────────────────────────────────
DROP FUNCTION IF EXISTS public.fn_reconcile_business(UUID);

CREATE OR REPLACE FUNCTION public.fn_reconcile_business(p_business_id UUID)
RETURNS TABLE (
  business_id    UUID,
  domain         TEXT,
  anomaly_type   TEXT,
  severity       TEXT,
  entity_table   TEXT,
  entity_id      TEXT,
  current_value  TEXT,
  expected_value TEXT,
  probable_cause TEXT,
  detail         TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
BEGIN
  -- Garde d'accès explicite pour les contextes utilisateur. En contexte
  -- service/admin (auth.uid() absent) le RLS + le filtre business_id suffisent.
  BEGIN
    IF auth.uid() IS NOT NULL
       AND NOT EXISTS (
         SELECT 1 FROM public.business_members bm
          WHERE bm.business_id = p_business_id
            AND bm.user_id = auth.uid()
            AND bm.is_active = true
            AND bm.deleted_at IS NULL
       )
    THEN
      RAISE EXCEPTION 'access_denied' USING ERRCODE = '42501';
    END IF;
  EXCEPTION
    WHEN insufficient_privilege THEN RAISE;
    WHEN OTHERS THEN NULL;  -- schéma d'identité absent (base de test isolée)
  END;

  -- ══ VENTES & PAIEMENTS ══════════════════════════════════════════════════════

  -- 1. paid_amount vente vs somme des règlements (non remboursés).
  --    Restreint aux ventes ayant AU MOINS un règlement sale_payments : une
  --    vente cash/POS payée immédiatement n'écrit pas dans sale_payments (le
  --    paiement direct est porté par paid_amount), et ne doit donc pas être
  --    comparée à une somme de règlements nulle.
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'sales', 'sale_paid_amount_mismatch', 'warning',
           'sales', s.id::TEXT,
           'paid=' || COALESCE(s.paid_amount,0)::TEXT,
           'payments_sum=' || COALESCE(pm.sum_paid,0)::TEXT,
           'Paiement enregistré sans mise à jour cohérente de la vente, ou règlement remboursé non répercuté.',
           'Écart=' || ROUND((COALESCE(s.paid_amount,0) - COALESCE(pm.sum_paid,0))::NUMERIC, 2)::TEXT
      FROM public.sales s
      JOIN (
        SELECT sp.sale_id, SUM(sp.amount) AS sum_paid
          FROM public.sale_payments sp
         WHERE sp.refunded_at IS NULL
         GROUP BY sp.sale_id
      ) pm ON pm.sale_id = s.id
     WHERE s.business_id = p_business_id
       AND s.deleted_at IS NULL
       AND ABS(COALESCE(s.paid_amount,0) - COALESCE(pm.sum_paid,0)) > 0.01;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 2. Vente marquée payée mais reste dû
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'receivables', 'paid_status_with_balance', 'critical',
           'sales', s.id::TEXT,
           'paid_amount=' || COALESCE(s.paid_amount,0)::TEXT || ' / total=' || COALESCE(s.total_amount,0)::TEXT,
           'paid_amount >= total',
           'Statut payé incohérent avec un solde encore dû (paiement partiel mal clôturé).',
           'Reste=' || ROUND((COALESCE(s.total_amount,0) - COALESCE(s.paid_amount,0))::NUMERIC,2)::TEXT
      FROM public.sales s
     WHERE s.business_id = p_business_id
       AND s.deleted_at IS NULL
       AND s.payment_status = 'paid'
       AND (COALESCE(s.total_amount,0) - COALESCE(s.paid_amount,0)) > 0.01;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 3. Vente ouverte mais totalement payée (statut devrait être payé)
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'receivables', 'open_status_but_fully_paid', 'warning',
           'sales', s.id::TEXT,
           'status=' || s.payment_status::TEXT || ' paid=' || COALESCE(s.paid_amount,0)::TEXT,
           'payment_status=paid',
           'Le règlement a été encaissé mais le statut de créance n''a pas été clôturé.',
           'Total=' || COALESCE(s.total_amount,0)::TEXT
      FROM public.sales s
     WHERE s.business_id = p_business_id
       AND s.deleted_at IS NULL
       AND s.payment_status IN ('credit','partial','pending','overdue')
       AND COALESCE(s.paid_amount,0) >= COALESCE(s.total_amount,0) - 0.01
       AND COALESCE(s.total_amount,0) > 0;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 4. Vente annulée/remboursée avec règlements NON remboursés
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'sales', 'cancelled_sale_with_open_payment', 'critical',
           'sales', s.id::TEXT,
           'status=' || s.payment_status::TEXT || ' open_payments=' || COUNT(sp.id)::TEXT,
           '0 règlement actif sur une vente annulée',
           'Annulation sans remboursement des encaissements (argent reçu sur une vente annulée).',
           'Montant ouvert=' || COALESCE(SUM(sp.amount),0)::TEXT
      FROM public.sales s
      JOIN public.sale_payments sp ON sp.sale_id = s.id AND sp.refunded_at IS NULL
     WHERE s.business_id = p_business_id
       AND s.deleted_at IS NULL
       AND s.payment_status IN ('cancelled','refunded')
     GROUP BY s.id, s.payment_status;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 5. Doublons de clé d'idempotence de paiement (garde d''index redondante)
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'sales', 'duplicate_payment_idempotency_key', 'critical',
           'sale_payments', sp.sale_id::TEXT,
           'key=' || sp.idempotency_key || ' count=' || COUNT(*)::TEXT,
           '1 règlement par clé',
           'Répétition réseau non dédupliquée au niveau base.',
           'Doublons=' || COUNT(*)::TEXT
      FROM public.sale_payments sp
     WHERE sp.business_id = p_business_id
       AND sp.idempotency_key IS NOT NULL
     GROUP BY sp.sale_id, sp.idempotency_key
    HAVING COUNT(*) > 1;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 6. Paiement orphelin (vente absente) — normalement bloqué par FK
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'sales', 'orphan_payment', 'warning',
           'sale_payments', sp.id::TEXT,
           'sale_id=' || sp.sale_id::TEXT,
           'vente existante',
           'Règlement rattaché à une vente introuvable (suppression manuelle ou corruption).',
           NULL
      FROM public.sale_payments sp
      LEFT JOIN public.sales s ON s.id = sp.sale_id
     WHERE sp.business_id = p_business_id AND s.id IS NULL;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- ══ CRÉANCES / SUR-PAIEMENT ════════════════════════════════════════════════

  -- 7. Créance surpayée (paid > total)
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'receivables', 'overpaid_sale', 'warning',
           'sales', s.id::TEXT,
           'paid=' || COALESCE(s.paid_amount,0)::TEXT || ' total=' || COALESCE(s.total_amount,0)::TEXT,
           'paid <= total',
           'Règlement supérieur au total (erreur de saisie ou remise non appliquée).',
           'Excès=' || ROUND((COALESCE(s.paid_amount,0) - COALESCE(s.total_amount,0))::NUMERIC,2)::TEXT
      FROM public.sales s
     WHERE s.business_id = p_business_id
       AND s.deleted_at IS NULL
       AND COALESCE(s.paid_amount,0) > COALESCE(s.total_amount,0) + 0.01;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- ══ DÉPENSES ═══════════════════════════════════════════════════════════════

  -- 8. Doublons de dépense (même montant/date/libellé)
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'expenses', 'duplicate_expense', 'warning',
           'expenses', MIN(e.id::TEXT),
           COUNT(*)::TEXT || ' dépenses identiques',
           '1 dépense',
           'Double soumission réseau ou saisie répétée.',
           'Montant=' || e.amount::TEXT || ' date=' || e.expense_date::TEXT || ' libellé=' || COALESCE(e.description,'')
      FROM public.expenses e
     WHERE e.business_id = p_business_id
       AND e.deleted_at IS NULL
     GROUP BY e.amount, e.expense_date, e.description
    HAVING COUNT(*) > 1;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 9. Dépense payée sans moyen de paiement
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'expenses', 'paid_expense_without_method', 'info',
           'expenses', e.id::TEXT,
           'payment_status=paid, method=NULL',
           'payment_method renseigné',
           'Dépense marquée payée sans méthode (traçabilité de trésorerie incomplète).',
           NULL
      FROM public.expenses e
     WHERE e.business_id = p_business_id
       AND e.deleted_at IS NULL
       AND e.payment_status = 'paid'
       AND e.payment_method IS NULL;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- ══ STOCK ══════════════════════════════════════════════════════════════════

  -- 10. Écart products.stock_quantity vs somme warehouse_stock
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'stock', 'stock_quantity_drift',
           CASE WHEN ABS(COALESCE(p.stock_quantity,0) - COALESCE(ws.qty,0)) > 10 THEN 'critical' ELSE 'warning' END,
           'products', p.id::TEXT,
           'products.stock=' || COALESCE(p.stock_quantity,0)::TEXT,
           'warehouse_sum=' || COALESCE(ws.qty,0)::TEXT,
           'Le cache produit diverge du stock par entrepôt (mouvement legacy non répercuté ou correction manuelle).',
           'Écart=' || (COALESCE(p.stock_quantity,0) - COALESCE(ws.qty,0))::TEXT
      FROM public.products p
      LEFT JOIN (
        SELECT w.product_id, SUM(w.quantity) AS qty
          FROM public.warehouse_stock w
         GROUP BY w.product_id
      ) ws ON ws.product_id = p.id
     WHERE p.business_id = p_business_id
       AND COALESCE(ws.qty, 0) <> COALESCE(p.stock_quantity, 0);
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 11. Produit avec stock produit non nul mais AUCUNE ligne entrepôt
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'stock', 'stock_without_warehouse_row', 'info',
           'products', p.id::TEXT,
           'products.stock=' || COALESCE(p.stock_quantity,0)::TEXT,
           'au moins une ligne warehouse_stock',
           'Stock legacy non ventilé par entrepôt (les ventes kernel créent des lignes).',
           NULL
      FROM public.products p
     WHERE p.business_id = p_business_id
       AND COALESCE(p.stock_quantity,0) <> 0
       AND NOT EXISTS (SELECT 1 FROM public.warehouse_stock w WHERE w.product_id = p.id);
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 12. Doublons de clé d''opération de stock
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'stock', 'duplicate_stock_operation_key', 'critical',
           'stock_operations', MIN(so.id::TEXT),
           'key=' || so.operation_key::TEXT || ' count=' || COUNT(*)::TEXT,
           '1 opération par clé',
           'Idempotence stock contournée (double mouvement possible).',
           NULL
      FROM public.stock_operations so
     WHERE so.business_id = p_business_id
       AND so.operation_key IS NOT NULL
     GROUP BY so.operation_key
    HAVING COUNT(*) > 1;
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 13. Ligne warehouse_stock orpheline (produit ou entrepôt manquant)
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'stock', 'orphan_warehouse_stock', 'warning',
           'warehouse_stock', w.id::TEXT,
           'product=' || w.product_id::TEXT || ' warehouse=' || w.warehouse_id::TEXT,
           'relations valides',
           'Ligne de stock rattachée à un produit/entrepôt introuvable.',
           NULL
      FROM public.warehouse_stock w
      LEFT JOIN public.products p ON p.id = w.product_id
      LEFT JOIN public.warehouses wh ON wh.id = w.warehouse_id
     WHERE w.business_id = p_business_id
       AND (p.id IS NULL OR wh.id IS NULL);
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  -- 14. Transfert incomplet : sortie transfer_out sans entrée transfer_in de même référence
  BEGIN
    RETURN QUERY
    SELECT p_business_id, 'stock', 'incomplete_transfer', 'warning',
           'inventory_movements', m.id::TEXT,
           'transfer_out ref=' || COALESCE(m.reference_id::TEXT,'∅'),
           'une jambe transfer_in de même référence',
           'Transfert inter-entrepôts partiellement enregistré (sortie sans entrée).',
           'Produit=' || m.product_id::TEXT || ' qté=' || m.quantity::TEXT
      FROM public.inventory_movements m
     WHERE m.business_id = p_business_id
       AND m.movement_type = 'transfer_out'
       AND NOT EXISTS (
         SELECT 1 FROM public.inventory_movements i
          WHERE i.business_id = m.business_id
            AND i.reference_id = m.reference_id
            AND i.movement_type = 'transfer_in'
       );
  EXCEPTION WHEN OTHERS THEN NULL;
  END;

  RETURN;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_reconcile_business(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_reconcile_business(UUID) TO authenticated, service_role;

-- ── Correction sûre : aligner products.stock_quantity sur le total entrepôt ──
-- C'est la SEULE correction auto-proposée : la valeur attendue (somme des
-- lignes warehouse_stock) est démontrable. Idempotente + journalisée.
DROP FUNCTION IF EXISTS public.fn_reconcile_apply_stock_fix(UUID, UUID, UUID);

CREATE OR REPLACE FUNCTION public.fn_reconcile_apply_stock_fix(
  p_business_id UUID,
  p_product_id  UUID,
  p_actor       UUID DEFAULT NULL
)
RETURNS TABLE (
  ok BOOLEAN, already_corrected BOOLEAN, product_id UUID,
  old_qty NUMERIC, new_qty NUMERIC, message TEXT
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_old NUMERIC;
  v_expected NUMERIC;
  v_key TEXT;
  v_exists BOOLEAN;
BEGIN
  SELECT p.stock_quantity INTO v_old
    FROM public.products p
   WHERE p.id = p_product_id AND p.business_id = p_business_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RETURN QUERY SELECT FALSE, FALSE, p_product_id, NULL::NUMERIC, NULL::NUMERIC, 'Produit introuvable';
    RETURN;
  END IF;

  SELECT COALESCE(SUM(w.quantity), 0) INTO v_expected
    FROM public.warehouse_stock w
   WHERE w.product_id = p_product_id;

  v_key := 'stock_qty:' || p_product_id::TEXT || ':expected=' || v_expected::TEXT;

  -- Idempotence : une correction identique a déjà été journalisée.
  SELECT EXISTS (
    SELECT 1 FROM public.reconciliation_correction_log l
     WHERE l.business_id = p_business_id
       AND l.anomaly_type = 'stock_quantity_drift'
       AND l.entity_id = p_product_id::TEXT
       AND l.idempotency_key = v_key
  ) INTO v_exists;

  IF v_old = v_expected THEN
    RETURN QUERY SELECT TRUE, TRUE, p_product_id, v_old, v_expected, 'Déjà cohérent';
    RETURN;
  END IF;

  IF v_exists THEN
    RETURN QUERY SELECT TRUE, TRUE, p_product_id, v_old, v_expected, 'Correction déjà appliquée (journal)';
    RETURN;
  END IF;

  UPDATE public.products SET stock_quantity = v_expected WHERE id = p_product_id;

  INSERT INTO public.reconciliation_correction_log
    (business_id, anomaly_type, entity_table, entity_id, action,
     before_value, after_value, applied_by, idempotency_key, metadata)
  VALUES
    (p_business_id, 'stock_quantity_drift', 'products', p_product_id::TEXT,
     'align_stock_to_warehouse_sum', v_old::TEXT, v_expected::TEXT, p_actor, v_key,
     jsonb_build_object('source', 'fn_reconcile_apply_stock_fix'));

  RETURN QUERY SELECT TRUE, FALSE, p_product_id, v_old, v_expected, 'Stock aligné sur le total entrepôt';
END;
$$;

REVOKE ALL ON FUNCTION public.fn_reconcile_apply_stock_fix(UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_reconcile_apply_stock_fix(UUID, UUID, UUID) TO authenticated, service_role;
