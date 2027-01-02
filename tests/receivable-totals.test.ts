import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { summarizeReceivableTotals } from '../lib/finance/receivableTotals';

// Convertisseur de test : HTG natif, USD × 130, toute devise inconnue → null
// (reproduit makeToReport quand le taux n'est pas exploitable).
const convert = (amount: number, currency?: string | null): number | null => {
  const c = currency ?? 'HTG';
  if (c === 'HTG') return amount;
  if (c === 'USD') return amount * 130;
  return null;
};

describe('summarizeReceivableTotals — totaux créances multi-devises', () => {
  test('convertit chaque devise dans la devise de rapport avant d’additionner', () => {
    const totals = summarizeReceivableTotals(
      [
        { balanceDue: 1000, currency: 'HTG', status: 'open' },
        { balanceDue: 100, currency: 'USD', status: 'open' }, // 13 000 HTG
      ],
      convert,
    );
    assert.equal(totals.totalOutstanding, 14000);
    assert.equal(totals.unconvertedCount, 0);
    assert.equal(totals.totalOverdue, 0);
  });

  test('ne mélange pas 100 USD et 5 000 HTG en un faux 5 100', () => {
    const totals = summarizeReceivableTotals(
      [
        { balanceDue: 100, currency: 'USD', status: 'overdue' },
        { balanceDue: 5000, currency: 'HTG', status: 'open' },
      ],
      convert,
    );
    assert.equal(totals.totalOutstanding, 18000);
    assert.equal(totals.totalOverdue, 13000);
  });

  test('exclut une devise sans taux et la compte comme incomplète', () => {
    const totals = summarizeReceivableTotals(
      [
        { balanceDue: 500, currency: 'HTG', status: 'open' },
        { balanceDue: 75, currency: 'EUR', status: 'overdue' },
      ],
      convert,
    );
    assert.equal(totals.totalOutstanding, 500);
    assert.equal(totals.totalOverdue, 0);
    assert.equal(totals.unconvertedCount, 1);
  });

  test('classe les statuts overdue/critical dans le retard, pas open/due_soon', () => {
    const totals = summarizeReceivableTotals(
      [
        { balanceDue: 100, currency: 'HTG', status: 'overdue' },
        { balanceDue: 200, currency: 'HTG', status: 'critical' },
        { balanceDue: 300, currency: 'HTG', status: 'due_soon' },
        { balanceDue: 400, currency: 'HTG', status: 'open' },
      ],
      convert,
    );
    assert.equal(totals.totalOutstanding, 1000);
    assert.equal(totals.totalOverdue, 300);
  });

  test('ignore les soldes nuls/invalides sans les compter comme devise exclue', () => {
    const totals = summarizeReceivableTotals(
      [
        { balanceDue: 0, currency: 'EUR', status: 'overdue' },
        { balanceDue: null, currency: 'USD', status: 'open' },
        { balanceDue: '150', currency: 'HTG', status: 'open' },
      ],
      convert,
    );
    assert.equal(totals.totalOutstanding, 150);
    assert.equal(totals.unconvertedCount, 0);
  });
});
