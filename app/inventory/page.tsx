import {
  getInventory,
  getInventoryMovements,
  getTransferContext,
  getTransferHistory,
} from '../actions/inventory';
import { InventoryClient } from './InventoryClient';

export default async function InventoryPage() {
  // Tous les jeux de données sont récupérés en parallèle côté serveur —
  // aucun spinner de chargement côté client pour le rendu initial.
  const [inventory, movements, transferContext, transfers] = await Promise.all([
    getInventory().catch(() => []),
    getInventoryMovements(50).catch(() => []),
    getTransferContext().catch(() => ({ warehouses: [], stock: [], products: [] })),
    getTransferHistory(50).catch(() => []),
  ]);

  return (
    <InventoryClient
      initialInventory={inventory}
      initialMovements={movements}
      initialTransferContext={transferContext}
      initialTransfers={transfers}
    />
  );
}
