# Mini Redirect Tester — V2.1

**Recette HTTP et chaînes de redirections avec Bash + curl**

Un outil léger et gratuit pour vérifier un plan de redirection SEO, contrôler les statuts HTTP d'une liste d'URL, suivre chaque saut et retrouver les erreurs réelles dans des CSV.

Le script tourne sur votre machine et utilise sa connexion. Il ne contient aucune donnée client, ne nécessite pas de compte et n'envoie pas les résultats vers un service tiers.

## Aperçu dans le terminal

![Mini Redirect Tester : suivi des redirections HTTP 301 jusqu'aux réponses 200](assets/terminal-preview.png)

*Illustration réalisée à partir d'une capture anonymisée : les domaines, chemins et volumes sont fictifs.*

## Démarrage rapide

1. Télécharger le dépôt avec le bouton **Code → Download ZIP**, puis décompresser l'archive.
2. Ouvrir le dossier `redirect-tester`.
3. Y créer un fichier `liste_urls.txt` en UTF-8 : une URL absolue HTTP(S) par ligne, sans en-tête. Voir [exemple_urls.txt](exemple_urls.txt).
4. Ouvrir un terminal Bash dans ce dossier.

**Sur macOS**, si le ZIP a été décompressé dans le dossier Téléchargements sous le nom par défaut :

```bash
cd ~/Downloads/seo-toolbox-main/redirect-tester
```

**Sur Linux**, adapter le chemin du dossier extrait. **Sur Windows**, utiliser WSL (Bash) et adapter le chemin, par exemple :

```bash
cd "/mnt/c/Users/VOTRE_NOM/Downloads/seo-toolbox-main/redirect-tester"
```

Le script `.sh` ne s'exécute pas directement dans PowerShell ou l'invite de commandes Windows. Aucun dossier système particulier n'est requis.

### Lancer un petit lot pilote

```bash
bash Recette_HTTP_redirections_V2_1.sh liste_urls.txt --limit 20
```

### Continuer la recette

```bash
bash Recette_HTTP_redirections_V2_1.sh liste_urls.txt
```

Les URL déjà traitées (y compris les 404, par exemple) sont ignorées à la reprise. La liste est dédupliquée ; les lignes vides et celles commençant par `#` sont ignorées. Les paramètres d'URL restent inchangés : filtrer en amont si nécessaire.

Prérequis : Bash, curl récent et les utilitaires usuels (`awk`, `grep`, `date`, `mktemp`…). Aucune bibliothèque Python n'est requise pour le script.

## Paramètres personnalisables

| Option | Défaut | Comportement |
| --- | --- | --- |
| `--method HEAD\|GET` | HEAD | HEAD vérifie les en-têtes ; GET permet de confirmer des réponses différentes. |
| `--delay SECONDES` | 1 | Pause entre toutes les requêtes, sauts et tentatives compris (entier ≥ 1). |
| `--max-hops N` | 10 | Nombre maximal de redirections suivies (1 à 30). |
| `--limit N` | 0 | Maximum d'URL sources non déjà traitées (0 = toutes). |
| `--output FICHIER.csv` | Automatique | Chemin du CSV de synthèse (dossier existant). |
| `--retries-429 N` | 3 | Nombre maximal de nouvelles tentatives par saut après un HTTP 429 (0 à 10). |
| `--wait-429 SECONDES` | 60 | Attente minimale initiale après un 429, doublée à chaque échec jusqu'au plafond. |
| `--max-wait-429 SECONDES` | 900 | Durée maximale d'une attente automatique (1 à 86 400 s). Si le serveur exige plus, le lot est suspendu sans ignorer le délai. |
| `--help` | — | Aide intégrée. |

Exemple : tester 50 URL en GET à trois secondes d'intervalle, avec cinq redirections au maximum et une attente initiale de 120 s en cas de 429.

```bash
bash Recette_HTTP_redirections_V2_1.sh liste_urls.txt --method GET --delay 3 --max-hops 5 --limit 50 --wait-429 120 --output "recette_GET.csv"
```

Pour changer de méthode ou de nombre maximal de sauts, utiliser un nouveau fichier de sortie.

## Comportement HTTP

Les requêtes sont séquentielles, jamais parallèles.

| Réponse | Action |
| --- | --- |
| 2xx | Fin de la chaîne. |
| 3xx | Enregistre Location et teste la destination relative ou absolue. |
| 4xx sauf 429 | Fin de la chaîne, statut exact sauvegardé ; URL source suivante. |
| 5xx | Fin de la chaîne ; URL suivante, sauf cas de suspension ci-dessous. |
| 429 | Pause globale, nouvelles tentatives bornées, puis suspension si la limitation persiste. |
| Boucle, limite de sauts, 3xx sans Location exploitable, URL invalide ou erreur de connexion | Résultat `redir error` et motif. |

### HTTP 429 : suivre la limitation du serveur

Chaque 429 est consigné immédiatement. L'attente respecte l'en-tête `Retry-After` lorsqu'il est exploitable (secondes ou date HTTP) et une attente minimale progressive (60, 120, 240 s avec les paramètres par défaut). Le même saut est retesté sans l'ajouter au nombre de redirections.

Après trois nouvelles tentatives infructueuses par défaut, le lot est suspendu. Si le serveur impose une attente supérieure au plafond automatique, le lot est également suspendu. Le délai de reprise est sauvegardé sur disque, même si le terminal est fermé pendant l'attente.

![Exemple fictif d'une limitation HTTP 429 persistante : temporisations progressives et suspension automatique du lot](assets/terminal-http-429.png)

*Illustration anonymisée du comportement en cas de limitation persistante. Les URL, le volume, le nombre de requêtes et l'identifiant du terminal sont fictifs.*

Un HTTP 503 avec Retry-After suspend également le lot ; trois 5xx ou trois erreurs réseau consécutifs le suspendent par précaution.

**Respecter les limitations des sites.** Ne pas supprimer le fichier de délai pour contourner une restriction, ne pas multiplier les crawls simultanés et ne pas changer d'IP pour poursuivre. En cas de limitations persistantes, arrêter et convenir d'un débit admissible avec le gestionnaire du site avant de reprendre.

## Structure des sorties

Le CSV de synthèse contient une ligne par tentative d'URL source. Par défaut, les fichiers sont créés à côté de la liste d'URL.

| Fichier | Contenu |
| --- | --- |
| `liste_urls_recette_HTTP_HEAD_v2_1.csv` | Synthèse par URL source : statuts initial et final, destination finale, nombre de sauts, résultat et motif. |
| `liste_urls_recette_HTTP_HEAD_v2_1_journal.csv` | Journal détaillé, une ligne immédiatement sauvegardée par requête : URL testée, HTTP, Location, tentative, délai, action et horodatage. |
| `liste_urls_recette_HTTP_HEAD_v2_1.csv.resume.txt` | État de reprise : URL terminées et paramètres de compatibilité. |
| `liste_urls_recette_HTTP_HEAD_v2_1_cooldown.txt` | Échéance minimale de reprise lors d'une limitation ; présent uniquement si nécessaire. |

### Colonnes de synthèse

`URL source`, `HTTP initial`, `URL finale testee`, `HTTP final`, `Redirections suivies`, `Resultat`, `Motif`, `Retry-After`, `Methode`, `Date test`, `Nb requetes`, `Nb HTTP 429`, puis trois colonnes par saut : `URL 1`, `HTTP 1`, `Location 1`, `URL 2`… jusqu'à `URL 11` par défaut (ou selon le maximum de sauts).

**Exemple :** A → 301 → B → 302 → C → 200 produit `HTTP initial = 301`, `HTTP final = 200`, `Redirections suivies = 2`, `Resultat = 2xx`, `URL finale testee = C`.

Location est la destination absolue résolue par curl, ou la valeur brute si elle n'est pas exploitable. En cas de 429 résolu, la synthèse retient le dernier statut du saut ; le journal garde toutes les tentatives.

Les CSV utilisent UTF-8 et le séparateur virgule. Ils sont importables dans Google Sheets ou Excel.

## Interruption et reprise

`Ctrl+C` interrompt le script. Les chaînes terminées et les requêtes déjà enregistrées restent disponibles. La chaîne en cours peut être retestée à la reprise.

Relancer la même commande et conserver ensemble tous les fichiers de suivi. Une URL ayant subi un incident peut avoir plusieurs lignes de synthèse après plusieurs reprises. Pour une nouvelle recette, choisir un nouveau CSV avec `--output`.

Pour garder les données de travail privées, placer les listes et résultats dans un dossier `local/`, ou hors du dépôt. Ne jamais publier de listes d'URL confidentielles ni d'exports clients.

## Points d'attention et tests

- Les résultats reflètent les réponses au moment du test, depuis la connexion utilisée et avec la méthode sélectionnée. Certains serveurs répondent différemment en HEAD et GET.
- Un 200 ne valide ni la pertinence SEO d'une destination, ni son indexabilité, ni l'absence de soft 404.
- La V2.1 a été testée sur un serveur HTTP local. Un lot pilote est recommandé avant une recette importante. Le comportement sur Windows/WSL n'a pas été vérifié sur une machine Windows.
- Les [tests automatisés](tests/) utilisent uniquement un serveur local de test et n'interrogent aucun site externe. Python 3 est requis uniquement pour lancer les tests :

```bash
python3 -m unittest discover -s tests -v
```

Voir également le [journal des versions](CHANGELOG.md).

## Crédits et licence

Conception, besoin fonctionnel et spécifications : **Déborah Botton**.

Réalisation technique, codage et tests : **ChatGPT (OpenAI)**, en collaboration avec Déborah Botton.

Publié sous [licence MIT](../LICENSE).
