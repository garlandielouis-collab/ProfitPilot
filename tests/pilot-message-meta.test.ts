import { describe, test } from 'node:test';
import assert from 'node:assert/strict';
import { normalizePilotMeta, pilotPeriodText } from '../lib/pilotMessage';

describe('normalizePilotMeta — métadonnées des réponses PilotAI', () => {
  test('extrait période, devise et indicateurs de l’enveloppe serveur', () => {
    const meta = normalizePilotMeta({
      period: { from: '2026-12-28', to: '2027-01-01', label: 'cette semaine' },
      currency: 'HTG',
      indicators: ['Chiffre d’affaires', 'Encaissements'],
    });
    assert.deepEqual(meta, {
      periodLabel: 'cette semaine',
      periodFrom: '2026-12-28',
      periodTo: '2027-01-01',
      currency: 'HTG',
      indicators: ['Chiffre d’affaires', 'Encaissements'],
    });
    assert.equal(pilotPeriodText(meta), 'cette semaine');
  });

  test('retombe sur l’intervalle ISO quand le libellé manque', () => {
    const meta = normalizePilotMeta({
      period: { from: '2026-12-01', to: '2026-12-31' },
      indicators: [],
    });
    assert.equal(pilotPeriodText(meta), '2026-12-01 → 2026-12-31');
  });

  test('accepte les anciens messages sans métadonnées et les formes invalides', () => {
    assert.equal(normalizePilotMeta(null), undefined);
    assert.equal(normalizePilotMeta(undefined), undefined);
    assert.equal(normalizePilotMeta('nope'), undefined);
    assert.equal(normalizePilotMeta({}), undefined);
    assert.equal(normalizePilotMeta({ period: 'x', indicators: 'y' }), undefined);
  });

  test('filtre les indicateurs non textuels sans échouer', () => {
    const meta = normalizePilotMeta({
      currency: 'USD',
      indicators: ['Marge', 42, null, '', 'Stock'],
    });
    assert.deepEqual(meta?.indicators, ['Marge', 'Stock']);
    assert.equal(meta?.currency, 'USD');
  });
});
