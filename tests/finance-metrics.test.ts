import { test, describe } from 'node:test';
import assert from 'node:assert/strict';

import {
  isRecognizedSaleStatus,
  SALE_STATUS_FILTER,
  revenueFromSales,
  cashCollectedFromSales,
  receivablesFromSales,
  expensesTotal,
  supplierDebtFromPurchases,
  grossProfit,
  netProfitEstimate,
  filterSalesByPeriod,
  summarizeFinance,
  type FinanceSaleRow,
} from '../lib/finance/metrics';

// Convertisseur de test : HTG identité, USD × 130 (taux déterministe).
const convert = (amount: number, currency?: string | null): number | null => {
  if (currency === 'USD') return amount * 130;
  if (currency === 'HTG' || !currency) return amount;
  return null; // devise inconnue sans taux
};

function sale(over: Partial<FinanceSaleRow> = {}): FinanceSaleRow {
  return {
    id: 's1',
    total_amount: 1000,
    paid_amount: 1000,
    balance_due: 0,
    currency: 'HTG',
    payment_status: 'paid',
    sale_date: '2026-01-15',
    ...over,
  };
}

describe('isRecognizedSaleStatus — annulations/remboursements exclus', () => {
  test('cancelled et refunded ne sont pas reconnus', () => {
    assert.equal(isRecognizedSaleStatus('cancelled'), false);
    assert.equal(isRecognizedSaleStatus('refunded'), false);
    assert.equal(isRecognizedSaleStatus('paid'), true);
    assert.equal(isRecognizedSaleStatus('partial'), true);
    assert.equal(isRecognizedSaleStatus('credit'), true);
    assert.equal(isRecognizedSaleStatus(null), true);
  });

  test('le filtre PostgREST liste exactement les statuts exclus', () => {
    assert.equal(SALE_STATUS_FILTER, '(cancelled,refunded)');
  });
});

describe('revenueFromSales — CA réalisé', () => {
  test('exclut les ventes annulées et remboursées', () => {
    const rows = [
      sale({ id: 'a', total_amount: 1000, payment_status: 'paid' }),
      sale({ id: 'b', total_amount: 500, payment_status: 'cancelled' }),
      sale({ id: 'c', total_amount: 300, payment_status: 'refunded' }),
    ];
    assert.equal(revenueFromSales(rows), 1000);
  });

  test('compte les ventes à crédit dans le CA (la vente est réalisée)', () => {
    const rows = [sale({ total_amount: 1000, paid_amount: 0, payment_status: 'credit' })];
    assert.equal(revenueFromSales(rows), 1000);
  });

  test('convertit les USD au taux fourni', () => {
    const rows = [sale({ total_amount: 10, currency: 'USD' })];
    assert.equal(revenueFromSales(rows, convert), 1300);
  });

  test('exclut une devise non convertible plutôt que d’inventer un taux', () => {
    const rows = [sale({ total_amount: 10, currency: 'EUR' })];
    assert.equal(revenueFromSales(rows, convert), 0);
  });
});

describe('cashCollectedFromSales — argent réellement encaissé', () => {
  test('utilise paid_amount et NON total_amount pour une vente à crédit', () => {
    const rows = [sale({ total_amount: 1000, paid_amount: 300, payment_status: 'partial' })];
    assert.equal(cashCollectedFromSales(rows), 300);
  });

  test('une vente crédit sans acompte ne compte pas en trésorerie', () => {
    const rows = [sale({ total_amount: 1000, paid_amount: 0, payment_status: 'credit' })];
    assert.equal(cashCollectedFromSales(rows), 0);
  });

  test('une vente annulée n’est pas de la trésorerie même avec un total', () => {
    const rows = [sale({ total_amount: 1000, paid_amount: 1000, payment_status: 'cancelled' })];
    assert.equal(cashCollectedFromSales(rows), 0);
  });

  test('repli legacy : vente paid sans paid_amount -> total', () => {
    const rows = [sale({ total_amount: 800, paid_amount: null, payment_status: 'paid' })];
    assert.equal(cashCollectedFromSales(rows), 800);
  });

  test('ne fait PAS de repli total pour une vente partielle à paid_amount nul', () => {
    const rows = [sale({ total_amount: 800, paid_amount: null, payment_status: 'partial' })];
    assert.equal(cashCollectedFromSales(rows), 0);
  });
});

describe('receivablesFromSales — créances dues', () => {
  test('somme le reste dû des ventes ouvertes', () => {
    const rows = [
      sale({ id: '1', total_amount: 1000, paid_amount: 300, balance_due: 700, payment_status: 'partial' }),
      sale({ id: '2', total_amount: 500, paid_amount: 0, balance_due: 500, payment_status: 'credit' }),
    ];
    assert.equal(receivablesFromSales(rows), 1200);
  });

  test('exclut les ventes soldées et annulées', () => {
    const rows = [
      sale({ id: '1', balance_due: 0, payment_status: 'paid' }),
      sale({ id: '2', balance_due: 400, payment_status: 'cancelled' }),
    ];
    assert.equal(receivablesFromSales(rows), 0);
  });

  test('recalcule (total − payé) si balance_due absent', () => {
    const rows = [sale({ total_amount: 1000, paid_amount: 400, balance_due: undefined, payment_status: 'partial' })];
    assert.equal(receivablesFromSales(rows), 600);
  });
});

describe('dépenses et dettes fournisseurs', () => {
  test('expensesTotal somme et convertit', () => {
    const rows = [
      { amount: 100, currency: 'HTG' },
      { amount: 20, currency: 'USD' },
    ];
    assert.equal(expensesTotal(rows, convert), 100 + 20 * 130);
  });

  test('supplierDebtFromPurchases utilise balance_due', () => {
    const rows = [
      { total_amount: 1000, balance_due: 400, currency: 'HTG' },
      { total_amount: 500, balance_due: 0, currency: 'HTG' },
    ];
    assert.equal(supplierDebtFromPurchases(rows), 400);
  });
});

describe('marges et bénéfice estimé', () => {
  test('grossProfit = CA − COGS ; netEstimate = marge − dépenses', () => {
    assert.equal(grossProfit(1000, 600), 400);
    assert.equal(netProfitEstimate(400, 150), 250);
  });
});

describe('filterSalesByPeriod — période sur date de vente', () => {
  const rows = [
    sale({ id: 'jan', sale_date: '2026-01-15' }),
    sale({ id: 'fev', sale_date: '2026-02-10' }),
    sale({ id: 'mar', sale_date: '2026-03-05' }),
  ];

  test('filtre inclusif', () => {
    const out = filterSalesByPeriod(rows, '2026-02-01', '2026-02-28');
    assert.deepEqual(out.map(r => r.id), ['fev']);
  });

  test('sans bornes retourne tout', () => {
    assert.equal(filterSalesByPeriod(rows).length, 3);
  });

  test('repli created_at si sale_date absent', () => {
    const out = filterSalesByPeriod(
      [sale({ id: 'x', sale_date: null, created_at: '2026-02-12T00:00:00Z' })],
      '2026-02-01', '2026-02-28',
    );
    assert.equal(out.length, 1);
  });
});

describe('summarizeFinance — synthèse cohérente', () => {
  test('distingue CA, encaissé, créances, dépenses et estimé', () => {
    const summary = summarizeFinance({
      sales: [
        sale({ id: '1', total_amount: 1000, paid_amount: 1000, payment_status: 'paid' }),
        sale({ id: '2', total_amount: 500, paid_amount: 100, balance_due: 400, payment_status: 'partial' }),
        sale({ id: '3', total_amount: 999, paid_amount: 999, payment_status: 'cancelled' }),
      ],
      expenses: [{ amount: 200, currency: 'HTG' }],
      purchases: [{ total_amount: 800, balance_due: 300, currency: 'HTG' }],
      cogs: 400,
    });

    assert.equal(summary.revenue, 1500);          // 1000 + 500 (annulée exclue)
    assert.equal(summary.cashCollected, 1100);    // 1000 + 100
    assert.equal(summary.receivablesDue, 400);
    assert.equal(summary.expenses, 200);
    assert.equal(summary.purchases, 800);
    assert.equal(summary.supplierDebt, 300);
    assert.equal(summary.grossMargin, 1100);      // 1500 − 400
    assert.equal(summary.netEstimate, 900);       // 1100 − 200
    assert.equal(summary.recognizedSalesCount, 2);
    assert.equal(summary.salesCount, 3);
  });
});
