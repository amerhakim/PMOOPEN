# Vendor management: how the data is connected

Everything is stored in PostgreSQL (nothing lives only in the browser or in files on disk). Files are stored as bytes
in their own rows. All money is kept in the currency of the purchase order; the reports also give it in QAR.

## Tables and relations

```
projects ─┬─< vendor_management_purchase_orders >── vendor_management_vendors ──< vendor_categories
          │        │
          │        ├─< po_line_items          (items; each has delivered_to_qds / delivered_to_customer flags)
          │        ├─< po_installments         (the payment schedule read from the terms)
          │        ├─< po_payments  ──< po_invoice_files   (the vendor's invoice of a payment; payment is optional)
          │        ├─< po_invoice_files        (vendor invoices of the PO, linked to a payment or not)
          │        ├─< delivery_notes          (delivery proof of the PO; purchase_order_id may be empty = a project file)
          │        ├─< po_approval_steps
          │        └─  quotation_file_*        (the source/quotation file, bytes inside the PO row)
          ├─< delivery_notes (project_id)      ├─< po_invoice_files (project_id)
          └─< payment_terms_contract_lines ─< payment_terms_payments   (what the client is invoiced and pays; not vendor money)
```

* A **vendor invoice** is its own record (`po_invoices`: number unique within its PO, dates, amount, notes). What is paid on it is
  the sum of the payments linked to it; its state is amount missing / unpaid / partly paid / paid, plus overdue when past
  its due date and not paid. Deleting an invoice deletes its files and keeps its payments; renaming it renames its payments' invoice no.
* The **payment schedule** (`po_installments`) is edited by hand on the PO page (percentage and amount follow each other).
* **Delivery notes and vendor invoices are two separate things**: separate tables, separate pages, separate upload forms.
  A file uploaded in one never shows up in the other (checked by the regression test).
* `purchase_orders.total_value` = sum of the lines minus `discount`; `total_paid` = sum of its payments;
  `remaining_in_po` = total_value - total_paid. They are cached columns kept up to date by the model (verified equal to the
  real sums on production before this release). Delivery statuses are derived from the lines' flags.
* Deleting: a vendor with POs cannot be deleted (database foreign key + model guard); deleting a PO deletes its payments,
  lines, installments and invoice files, and keeps its delivery notes as unlinked project files; deleting a payment keeps its
  invoice file with the PO.

## Guarantees the database itself gives (since migration 20261014120000)

* a PO number is unique in the whole system, ignoring case and spaces (stored trimmed);
* currency, status and delivery statuses can only hold the known values; amounts are not negative; a payment is above zero;
  a stored file is not empty;
* indexes on payment date, PO issue date, PO status, and the project/date of the file tables.

## Reporting views (read-only, use them from Excel/BI/SQL)

| view | one row per | the useful columns |
|---|---|---|
| `vendor_management_po_report` | purchase order | project, vendor, status, currency, `total_value`, `total_paid`, `remaining_in_po` and the same `_qar`, payment status, delivery statuses, counts of payments / payments with an invoice file / invoice files / delivery notes |
| `vendor_management_payment_report` | payment to a vendor | PO, project, vendor, date, invoice no., amount and `amount_qar`, number of invoice files |
| `vendor_management_invoice_report` | vendor invoice | PO, project, vendor, amount, paid, balance, payment state, overdue, the same in QAR, number of files |
| `vendor_management_project_report` | project | PO total, paid to vendors, remaining (all QAR), project invoices total / invoiced / collected (from the Invoices module), difference |

The QAR rates in the views are fixed (USD 3.64, SAR 0.970667, OMR 9.46684 per unit, the pegs); if a rate ever changes,
the views and `PurchaseOrder::QAR_RATES` must be changed together (new migration).

## Performance rules

* The quotation/source file bytes are in the PO row. Anything that shows many POs must use `PurchaseOrder.without_blobs`
  (lists, dropdowns, exports; file and payment rows already point at the PO this way). Lists of files use `.without_data`.
* The numbers on the cards are SQL aggregates (no loading of rows).
