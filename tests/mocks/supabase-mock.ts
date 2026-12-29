// ═══════════════════════════════════════════════════════════════════════════════
// Mock Supabase en mémoire pour les tests d'intégration de Customer Payment
// Recovery.
// Ce mock simule les tables nécessaires aux Server Actions de paiement.
// C'EST UN MOCK — ce n'est PAS une vraie base de données Supabase.
// ═══════════════════════════════════════════════════════════════════════════════

export type SaleRow = {
  id: string; business_id: string; total_amount: number; paid_amount: number | null;
  payment_status: string | null; currency: string; exchange_rate: number | null;
  deleted_at: string | null; invoice_number: string | null; customer_name: string | null;
  customer_id: string | null;
};

export type SalePaymentRow = {
  id: string; sale_id: string; business_id: string; amount: number; currency: string;
  payment_method: string; notes: string | null; received_by: string | null;
  created_at: string;
};

export type CustomerRow = {
  id: string; business_id: string; total_credit: number;
};

export type CustomerTransactionRow = {
  id: string; business_id: string; customer_id: string; transaction_date: string;
  type: string; amount: number; currency: string; description: string | null;
  reference_type: string | null; reference_id: string | null; created_by: string | null;
};

class MockQueryBuilder {
  private rows: any[];
  private filters: Array<(row: any) => boolean> = [];
  private limitCount: number | null = null;
  private _resolve: ((val: any) => void) | null = null;
  private _reject: ((err: any) => void) | null = null;

  constructor(rows: any[]) {
    this.rows = rows;
  }

  select(_cols: string = '*') { return this; }

  eq(col: string, val: any) {
    this.filters.push((row: any) => row[col] === val);
    return this;
  }

  is(col: string, val: any) {
    this.filters.push((row: any) => row[col] === val);
    return this;
  }

  not(col: string, val: any) {
    this.filters.push((row: any) => row[col] !== val);
    return this;
  }

  in_(col: string, vals: any[]) {
    this.filters.push((row: any) => vals.includes(row[col]));
    return this;
  }

  gte(col: string, val: any) {
    this.filters.push((row: any) => new Date(row[col]) >= new Date(val));
    return this;
  }

  ilike(col: string, pattern: string) {
    const regex = new RegExp(pattern.replace(/%/g, '.*').replace(/_/g, '.'), 'i');
    this.filters.push((row: any) => regex.test(String(row[col] ?? '')));
    return this;
  }

  limit(n: number) { this.limitCount = n; return this; }

  order(_col: string, _opts?: any) { return this; }

  async maybeSingle() {
    await new Promise((r) => setTimeout(r, 0));
    const filtered = this.rows.filter((r) => this.filters.every((f) => f(r)));
    const count = this.limitCount ? filtered.slice(0, this.limitCount) : filtered;
    if (count.length === 0) return { data: null, error: null };
    if (count.length > 1) return { data: null, error: { message: 'Multiple rows' } };
    return { data: count[0], error: null };
  }

  async insert(row: any) {
    await new Promise((r) => setTimeout(r, 0));
    const id = row.id || `mock-${Date.now()}-${Math.random().toString(36).slice(2)}`;
    const newRow = { ...row, id };
    this.rows.push(newRow);
    return { data: [{ ...newRow }], error: null };
  }

  async update(values: any) {
    await new Promise((r) => setTimeout(r, 0));
    const filtered = this.rows.filter((r) => this.filters.every((f) => f(r)));
    for (const row of filtered) {
      Object.assign(row, values);
    }
    return { data: filtered.map((r) => ({ ...r })), error: null };
  }

  async select(_cols: string = '*') {
    await new Promise((r) => setTimeout(r, 0));
    return this;
  }

  async single() {
    await new Promise((r) => setTimeout(r, 0));
    return { data: this.rows[0], error: null };
  }
}

export class MockSupabase {
  private tables: Map<string, any[]> = new Map();

  constructor(initialData?: Record<string, any[]>) {
    this.tables.set('sales', []);
    this.tables.set('sale_payments', []);
    this.tables.set('customers', []);
    this.tables.set('customer_transactions', []);
    if (initialData) {
      for (const [table, rows] of Object.entries(initialData)) {
        if (this.tables.has(table)) {
          this.tables.get(table)!.push(...rows);
        }
      }
    }
  }

  from(table: string) {
    const rows = this.tables.get(table);
    if (!rows) throw new Error(`Unknown table: ${table}`);
    return new MockQueryBuilder(rows);
  }

  getTable(table: string): any[] {
    return this.tables.get(table) || [];
  }

  reset() {
    for (const [table] of this.tables) {
      this.tables.get(table)!.length = 0;
    }
  }

  // Accès auth pour getBusinessContext
  auth = {
    getUser: async () => ({
      data: { user: { id: 'user-1', user_metadata: {} } },
      error: null,
    }),
  };
}
