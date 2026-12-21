# Household finances (Firefly III)

Firefly III at <https://finance.goclan.org> is the household ledger; lgo and sgo share one login
behind Authelia. Menu names below are Firefly's German UI. The setup is in
`machines/ernst/containers/firefly.nix`.

## What runs by itself

| When | What |
|---|---|
| 06:30 daily | DKB import for Lutz and Sarinah (Enable Banking). Card payments get the merchant, transfers between own accounts are booked once (by the sender). |
| On import | Rule group **Import (DKB)** sets categories and turns savings-plan debits into transfers to the depots. |
| 09:00 daily | Consent check. ntfy 14/7/3/1 days before a bank consent expires (every 90 days), with the renewal steps. |

Start of the ledger: opening balances on 30.11.2026. Nothing before that is imported.

## One-time setup (about 30 minutes, together)

| Firefly area | Do | Why |
|---|---|---|
| **Kategorien** | Keep the ones the rules create. Add only *Kleidung, Gesundheit, Freizeit, Haushalt, Geschenke, Bargeld, Sonstiges*. Stay under ~15. | Few categories make the weekly check fast. |
| **Budgets** | Monthly budgets for *variable* spending only: Lebensmittel, Online-Einkauf, Freizeit, Kleidung, Haushalt. Set amounts after the first full month (January) from what was actually spent. Then in **Regeln → Import (DKB)**, edit each matching rule and add the action *Setze Budget auf ..*. | Budgets are the "how much is left this month" view in the meeting. |
| **Abonnements** | One per fixed payment: Darlehensrate, Strom (LichtBlick), Vodafone, Krankenversicherung (DBV), Kita (AWO), Spotify, Microsoft, DigitalOcean, Heise, Garmin. Amount min/max ±10 %, repeat *monatlich*. Then in the matching rule add the action *Link zu einem Abonnement ...*. | Shows what has been paid this month and flags price changes and missed payments. |
| **Sparschweine** | On *Tagesgeldkonto Go*: *Notgroschen* (target: 3 months of spending), *Urlaub 2027*, *Reparaturen/Auto*, *Weihnachten*. | Splits the savings account into goals. |
| **Schlagwörter** | Only three: `steuer` (Krankenversicherung, Kita, Spenden, Fortbildung), `beihilfe-offen` (medical bill not yet claimed), `erstattung-offen` (money owed back). | Tags are a to-do list and the tax-return filter, not a second category system. |
| **Gruppen** | Optional: group Abonnements into *Fixkosten* and *Abos*. | Ordering only. |
| **Regeln** | Already set up. Extend in the meeting (below). | |
| **Daueraufträge** | **Do not create.** The import books the real payments; a Dauerauftrag would book each one twice. Only for money outside DKB (cash). | |
| **Webhooks** | Not needed. | |

## Weekly check (Sunday, 15–20 minutes)

1. **Kontostände (2 min).** *Übersicht*. Anything surprising? Once a month, compare one balance with the DKB app.
2. **Ohne Kategorie (5 min).** <https://finance.goclan.org/categories/list/no-category>. Give each a category. If a payee will come again, open **Regeln → Import (DKB)** and add the payee as a trigger to the right rule (*Zielkonto-Name enthält..*), so it is automatic next time.
3. **Budgets (3 min).** <https://finance.goclan.org/budgets>. Where is the month running over? Decide one thing, not a plan.
4. **Abonnements (2 min).** <https://finance.goclan.org/subscriptions>. Paid as expected? A new price or an unknown subscription: keep, cancel, or note.
5. **Sparen (3 min).** Move this week's amount to the Tagesgeld in the DKB app, then add it to the piggy bank: **Sparschweine →** the piggy bank's **+** (*Geld zum Sparschwein übertragen*).
6. **Offene Punkte (2 min).** **Schlagwörter → `beihilfe-offen`** and **`erstattung-offen`**: claim, chase, or remove the tag when the money has arrived.

**First Sunday of the month, plus 10 minutes:** **Berichte →** *Standardfinanzbericht* for last month, both Girokonten. Adjust the budget amounts. Note the depot values from the DKB app (Firefly's depots only count money paid in, not market value).

## Asking instead of clicking

Your own Hermes (@hermes for Lutz, @hermes-sgo for Sarinah, in Element; or Open WebUI) can read the ledger and record transactions. The family agent in room "Go" and voice through Home Assistant cannot:
"Was haben wir diesen Monat für Lebensmittel ausgegeben?", "Wie ist der Kontostand?",
"Trag 20 € bar für den Flohmarkt ein". It records only when asked and repeats what it booked.

## When something is off

| Symptom | Do |
|---|---|
| ntfy "DKB-Zugang … läuft ab" | Follow the three steps in the message. The new configuration file goes to `root@ernst:/srv/state/firefly-importer/inbox/`; a confirmation follows. |
| Balance differs from DKB | Export the account's Umsatzliste (CSV) from DKB and compare; the opening balance is 30.11.2026. |
| A transfer between our own accounts shows twice | The sending account's consent had lapsed; delete the duplicate and renew the consent. |
| No new transactions in the morning | `ssh root@ernst journalctl -M firefly -u firefly-importer-auto -n 50` |
