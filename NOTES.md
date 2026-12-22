# Mak 7

Outil open source pour tester la stabilité d'un Mac, inspiré d'OCCT (https://www.ocbase.com/).

## Constats du 16/12/2026

- OCCT existe pour Windows et Linux. Aucune page lue ne mentionne macOS.
- OCCT est gratuit pour un usage personnel, avec des tests limités à une heure.
- Ses tests : processeur, mémoire, carte graphique, mémoire vidéo, disque, alimentation, et combinés. Il signale les erreurs de calcul, en plus de faire chauffer.
- Recherche rapide : aucun équivalent open source complet trouvé pour les Mac Apple Silicon.
- Machine de développement : MacBook M3 Pro, 18 Go, macOS 27.2.1, Xcode 27.3.

## Pourquoi (Oumar, 16/12/2026)

- Le craft : faire notre propre version avec soin, à partir de notre vécu et de nos inspirations. Que d'autres outils existent n'est pas une raison de ne pas le faire. On respecte leur travail.
- Apprendre en construisant tout nous-mêmes.
- Open source, pour la communauté.
- Le résultat peut devenir très différent d'OCCT. Rien n'est figé.

## Décidé

- Le nom : Mak 7. Mak pour Maki dans Jujutsu Kaisen, surtout sa dernière évolution : la puissance brute. Et Mach 7, sept fois la vitesse du son. La commande s'appelle `mak7`.
- Mac d'abord, tout en Swift.
- Plus tard, si l'envie est là : d'autres systèmes, avec peut-être une base commune en Rust et les parties Mac en Swift.
- Première brique : test du processeur dans le terminal (charge, erreurs de calcul, température, ralentissements). Fait.
- Deuxième brique : test de la mémoire. Fait.
- Troisième brique : test de la carte graphique, partie calcul. Fait.
- Quatrième brique : app avec fenêtre. Première version faite. Il lui manque une icône.
- Un seul programme pour le terminal et la fenêtre. Ouvert comme app, il montre la fenêtre.
- Pilotable par les assistants IA, pas seulement Claude. Comme Rex : un petit fichier (une skill) qui renvoie vers la commande `mak7 skill`, dont le guide suit toujours la version installée.
- Plus tard peut-être, seulement si le besoin se confirme : un serveur MCP (une prise standard entre une IA et un outil), pour les apps de discussion qui ne peuvent pas lancer de commande.
- L'icône est un vrai test : un 7 en plastique transparent, tenu au pied et poussé vers le bas à gauche. Les couleurs montrent où ça force, comme en photoélasticité (une technique d'ingénieur : lumière polarisée à travers une pièce transparente). Tout est calculé par `icon/icon.swift`.
- La couleur est réservée au verdict : vert si tout va bien, rouge dès la première erreur. Le reste est neutre.

## À décider

- La licence.

## Ce qu'on a appris

- **Le compilateur triche (16/12/2026).** Si un calcul donne toujours le même résultat, il le fait une seule fois et saute les répétitions : le processeur ne travaille pas. On l'en empêche en relisant une valeur en mémoire à chaque tour.
- **Le code « évident » était 70 fois trop lent.** Le type Swift prévu pour calculer sur 32 nombres à la fois était traduit en calculs un par un. Une boucle simple est bien mieux traduite.
- **Comparer le résultat final ne suffit pas.** Une erreur d'un seul bit disparaissait dans 29 % des cas, effacée par l'arrondi. On additionne donc toutes les valeurs intermédiaires pour en garder la trace.
- **Le premier capteur trouvé n'était pas le bon.** Il affichait 59 °C quand mactop lisait 92 °C au même moment. Les capteurs placés sur les cœurs se lisent via le SMC, la petite puce qui gère chaleur et énergie.
- **La mémoire testée peut ne pas être de la mémoire.** macOS compresse ou envoie sur le disque ce qui ne sert pas. On verrouille donc la zone testée (`mlock`). Elle doit aussi dépasser de loin les caches, les petites mémoires rapides du processeur, sinon on ne relit que les caches.
- **Un bit bloqué ne se voit qu'une fois sur deux.** S'il est coincé à 1 et qu'on y écrit 1, tout semble bon. On écrit donc chaque motif puis son exact inverse.
- **Les autres programmes faussent la vitesse.** Sur un Mac occupé, le test n'a eu que 25 % du processeur et la vitesse affichée sautait de 85 % à 470 %. L'outil le signale maintenant.
- **La carte graphique arrange les calculs à sa façon.** Pour aller plus vite, Metal (l'outil d'Apple pour programmer la carte graphique) peut changer l'ordre des calculs, donc les derniers chiffres. En mode strict, elle donne exactement les mêmes résultats que le processeur, au bit près.
- **Pas de test de mémoire vidéo à part.** Sur une puce Apple, la carte graphique et le processeur partagent la même mémoire : le test mémoire couvre les deux.
- **Il faut garder la carte graphique occupée.** Si elle attend le processeur entre deux calculs, elle se repose. On garde donc trois lots de calculs en attente. Mesuré : 100 % d'activité à 1380 MHz, environ 17 W.
