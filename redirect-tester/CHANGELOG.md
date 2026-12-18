# Historique des versions

## 2.1 — 18 décembre 2026

- Gestion spécifique des HTTP 429 : attente progressive, prise en compte de Retry-After, nombre de tentatives et temps d'attente automatique bornés.
- Journal CSV sauvegardé après chaque requête, même au milieu d'une chaîne.
- Échéance de reprise conservée sur disque pendant une limitation.
- Les autres 4xx terminent uniquement la chaîne en cours.
- Suspension de précaution sur 503 avec Retry-After et séries de 5xx ou d'erreurs réseau.

## 2.0 — 18 décembre 2026

- Vérification des statuts HTTP et suivi des redirections saut par saut.
- Détection des boucles, des destinations invalides et de la limite de sauts.
- Export CSV de synthèse et reprise des URL terminées.
- Arrêt immédiat en cas de 429.
