# Electricity: Linky consumption and EDF Tempo costs

```
Enedis ──► MyElectricalData gateway ──► myelectricaldata ──► Home Assistant statistics
           (www.v2.myelectricaldata.fr)   (this container)     (myelectricaldata:*)
                                                                     │
api-couleur-tempo.fr ──► Tempo sensors ──┐                           ├── Electricity dashboard
  (colours, prices)                      ▼                           ├── Energy dashboard
                                   ntfy topic `energy` ◄─────────────┘
                                   (white and red days, monthly summary, late data)
```

- [MyElectricalData V2](https://myelectricaldata.github.io/myelectricaldata_new/local-client/)
  fetches consumption every morning, at 12:00 and at 18:00, and splits it and its
  cost by Tempo colour. Enedis publishes a day the next morning: nothing is live.
- `../home-assistant/packages/energy.yaml` holds the Tempo sensors, the totals with
  the subscription and the notifications; `../home-assistant/dashboards/energy-costs.yaml`
  the dashboard.
- Prices per kWh come from MyElectricalData, each day at the price of that day. It
  doesn't export the subscription: add a line to `electricitySubscription` in
  `machines/aspire` when EDF changes it (usually February and August).
- It keeps its data in `<volumeDir>/myelectricaldata/data`, longer than Enedis does
  (2 years by the half-hour, 3 years by the day).

## Setup

1. Enedis: in your [customer account](https://mon-compte-particulier.enedis.fr),
   enable the collection of hourly consumption. Days before that only have a total,
   spread evenly over the day, so their split by colour and cost are approximate.
2. MyElectricalData: create an account on <https://www.v2.myelectricaldata.fr> and
   copy the client ID and secret it shows. The secret is only shown once; the
   account settings can generate a new one. Then give the Enedis consent from the
   dashboard.
3. Home Assistant: check that the time zone is Europe/Paris and the currency EUR
   (Settings → System → General), then create a long-lived access token from an
   administrator's profile (Security tab).
4. ntfy: `nix run nixpkgs#ntfy-sh -- user hash` for a password,
   `nix run nixpkgs#ntfy-sh -- token generate` for a token.
5. `sops secrets/default.yaml`. Add these keys, without quotes around the values in
   `env`:

   ```yaml
   home-automation:
       home-assistant:
           env: |
               NTFY_AUTHORIZATION=Bearer <ntfy token>
       linky:
           pdl: "<14-digit meter number>"
       myelectricaldata:
           env: |
               MED_CLIENT_ID=<client ID>
               MED_CLIENT_SECRET=<client secret>
               SECRET_KEY=<output of: nix run nixpkgs#openssl -- rand -hex 32>
   ```

   In `notifications/ntfy/env`, append to the existing comma-separated lists:

   ```
   NTFY_AUTH_USERS=...,home-assistant:<bcrypt hash>:user
   NTFY_AUTH_ACCESS=...,home-assistant:energy:write-only
   NTFY_AUTH_TOKENS=...,home-assistant:<ntfy token>:energy
   ```

6. Deploy, and subscribe to the `energy` topic in the ntfy app (a user who is not
   an admin also needs `<user>:energy:read-only`).
7. MyElectricalData's page has no login, so it only listens on the server. Open a
   tunnel with `ssh -L 8100:localhost:8100 aspire`, then <http://localhost:8100>:
   1. Dashboard: on the meter's card, select EDF's current Tempo offer for 6 kVA.
      Do this before the export below, or the first days go to the wrong series.
   2. Synchronise, and check on the Tempo page that past colours are shown.
   3. Export → Home Assistant: turn MQTT Discovery off and Energy Dashboard on, with
      the URL `http://home-assistant:8123` and the access token. Keep the statistics
      prefix `myelectricaldata`. Test, save, then run a full import ("Complet").
8. Settings → Dashboards → Energy → Add consumption: add the six
   `myelectricaldata:consumption_<meter>_<colour>_<hp|hc>` statistics, each with its
   `cost_` counterpart as the entity tracking the costs. For the subscription, add
   `Electricity subscription energy` (always 0 kWh) with `Electricity subscription
   cost`. It counts from the day after these sensors first run, and isn't added to
   earlier days; the Electricity dashboard includes it for every day.

The first sync can take days to fetch two years of history: all users of the
gateway share Enedis' limits, and recent days go first. Once the history is there,
run another full import, because the scheduled ones only add newer hours.

## Troubleshooting

- `just logs podman-home-automation-myelectricaldata`, and the sync status on its
  page. Nothing fails visibly when Enedis or the gateway is down, so Home Assistant
  sends a notification at 20:05 when the last imported day is over 3 days old.
- A day whose half-hourly data came after its daily total keeps an approximate
  split. A full import corrects it, along with later corrections by Enedis: it
  replaces the statistics with everything in MyElectricalData's own database.
- `hc` is off-peak (22:00 to 06:00) and `hp` peak.
