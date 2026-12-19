# ДЗ 3 — Графова база даних Neo4j на прикладі MovieLens 1M

Датасет: [MovieLens 1M](https://grouplens.org/datasets/movielens/1m/) — 6 040 користувачів, 3 883 фільми, 1 000 209 оцінок.

---

## Частина 1 — Схема графа

### Діаграма

```
                        (:Genre {name})
                               ▲
                               │ :HAS_GENRE
                               │
(:User {userId, gender, age, occupation}) ──:RATED {rating, timestamp}──▶ (:Movie {movieId, title, year})
```

Скриншот схеми з Neo4j Browser (`CALL db.schema.visualization()`):

![Схема графа](screenshots/01_schema.png)

### 1. Які сутності стали вузлами, а які — ребрами? Чому?

Вузлами стали об'єкти, які існують самі по собі і з яких починаються запити: користувач, фільм, жанр. Ребрами стали зв'язки між об'єктами: оцінка фільму, належність до жанру.

### 2. Оцінка — ребро `(User)-[:RATED]->(Movie)` чи окремий вузол `(Rating)`?

Я обрав ребро з властивостями `rating` і `timestamp`.

Аргументи за ребро для цього датасету:
- у MovieLens одна оцінка — це рівно два учасники і два атрибути. Немає нічого, що треба було б підвісити до оцінки;
- головні запити (спільні фільми, рекомендації, шляхи між користувачами) — це обходи User - Movie - User. З окремим вузлом кожен крок подвоюється, а кількість об'єктів у базі зростає втричі;
- один користувач оцінює фільм один раз, тому історія змін не потрібна.

Окремий вузол `Rating` був би кращим, якби оцінка мала власні зв'язки: текстовий відгук, лайки інших користувачів на відгук, прив'язка до сесії перегляду. Тоді оцінка стає самостійною сутністю — і має бути вузлом.

### 3. Чому жанри вигідніше зберігати як вузли `Genre`, а не як список у властивості `Movie`?

1. Для запиту "всі трилери" Neo4j знаходить один вузол `Genre {name: 'Thriller'}` за індексом і йде його ребрами до 492 фільмів. Зі списком `m.genres = ['Thriller', ...]` довелося б перебрати всі 3 883 фільми і в кожному перевірити список — індекс по елементах списку не допомагає.
2. Назва жанру зберігається один раз, тому неможливі варіанти на кшталт `"Sci-Fi"` / `"SciFi"` / `"sci-fi"`.
3. До жанру можна додати зв'язки та властивості: опис, батьківський жанр (`(:Genre)-[:SUBGENRE_OF]->(:Genre)`), вподобання користувачів (`(:User)-[:LIKES]->(:Genre)`).

Мінус цього рішення: жанрів лише 18, тому кожен з них стає супервузлом.

---

## Частина 2 — Завантаження даних

### 0. Обмеження унікальності (вони ж — індекси)

```cypher
CREATE CONSTRAINT user_id IF NOT EXISTS
FOR (u:User) REQUIRE u.userId IS UNIQUE;
```

- Гарантують, що в базі не буде двох вузлів з однаковим ключем.
- Кожне обмеження автоматично створює індекс. Тому я створюю їх на самому початку: `MERGE` для кожного рядка CSV спочатку шукає вузол за ключем, і без індексу кожен такий пошук — це повний перебір вузлів з цим лейблом.
- `IF NOT EXISTS` — щоб скрипт можна було запускати повторно.

### 1. Користувачі

```cypher
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender     = row.gender,
    u.age        = toInteger(row.age),
    u.occupation = toInteger(row.occupation);
```

- `LOAD CSV WITH HEADERS` читає файл рядок за рядком; `row` — словник з ключами-назвами колонок. `file:///` вказує на папку `import/`, змонтовану в контейнер.
- `toInteger()` — `LOAD CSV` читає всі значення як рядки. Без конвертації `userId` був би `"1"`, і `MATCH (u:User {userId: 1})` нічого б не знайшов.
- `MERGE` замість `CREATE` — «знайди або створи», тому повторний запуск не створює дублів.
- У `MERGE` — лише ключ, решта — у `SET`. `MERGE` порівнює всі перелічені властивості: якби там був `age`, зміна віку в CSV створила б другий вузол з тим самим `userId`.

### 2. Фільми

```cypher
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
WITH row, trim(row.title) AS fullTitle
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = trim(substring(fullTitle, 0, size(fullTitle) - 6)),
    m.year  = toInteger(substring(fullTitle, size(fullTitle) - 5, 4));
```

Назва в датасеті має вигляд `"Toy Story (1995)"`. Останні 6 символів — завжди `(YYYY)`, тому `substring` відрізає рік у окрему властивість. Перевірив на всіх 3 883 назвах, включно з одним записом без пробілу перед роком: `"Associate, The (L'Associe)(1982)"` — саме через нього назва обрізається на 6 символів і потім `trim`, а не на 7.

### 3. Жанри та ребра `HAS_GENRE`

```cypher
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MATCH (m:Movie {movieId: toInteger(row.movieId)})
UNWIND split(row.genres, '|') AS genreName
MERGE (g:Genre {name: genreName})
MERGE (m)-[:HAS_GENRE]->(g);
```

- `split("Animation|Children's|Comedy", '|')` → список жанрів; `UNWIND` розгортає його в окремі рядки (один фільм з 3 жанрами → 3 рядки).
- `MATCH` для фільму — він уже створений на кроці 2, його треба лише знайти.
- `MERGE` для жанру — кожен з 18 жанрів створюється один раз, хоча трапляється тисячі разів.
- `MERGE` для ребра — щоб повторний запуск не дублював `HAS_GENRE`.

### 4. Індекси

```cypher
CREATE INDEX movie_title IF NOT EXISTS FOR (m:Movie) ON (m.title);
SHOW INDEXES YIELD name, type, labelsOrTypes, properties, state;
```

Головні індекси (`user_id`, `movie_id`, `genre_name`) уже створені обмеженнями з кроку 0 — це саме ті ключі, за якими наступний крок шукає вузли для мільйона ребер. Додатково створив індекс на `Movie.title` для пошуку фільмів за назвою.

![Індекси](screenshots/02_indexes.png)

### 5. Оцінки — `apoc.periodic.iterate`

```cypher
CALL apoc.periodic.iterate(
  "LOAD CSV WITH HEADERS FROM 'file:///ratings.csv' AS row RETURN row",
  "MATCH (u:User  {userId:  toInteger(row.userId)})
   MATCH (m:Movie {movieId: toInteger(row.movieId)})
   MERGE (u)-[r:RATED]->(m)
   SET r.rating    = toInteger(row.rating),
       r.timestamp = toInteger(row.timestamp)",
  {batchSize: 10000, parallel: false}
)
YIELD batches, total, timeTaken, failedOperations, errorMessages
RETURN batches, total, timeTaken, failedOperations, errorMessages;
```

- Мільйон ребер в одній транзакції Neo4j тримає в пам'яті до коміту — це ризик падіння через пам'ять або таймаут, і при падінні відкочується все.
- `apoc.periodic.iterate` приймає два запити: перший постачає рядки, другий обробляє їх батчами по 10 000, кожен батч — окрема транзакція. Вийшов 101 батч.
- `MATCH` для User і Movie — вузли вже існують; якщо в CSV трапиться неіснуючий id, рядок просто пропуститься.
- `MERGE` для ребра — захист від дублів при повторному запуску.
- `parallel: false` — паралельні батчі можуть одночасно блокувати той самий популярний фільм і впасти в deadlock.
- `CALL … YIELD … RETURN` — `CALL` викликає процедуру, `YIELD` обирає колонки з її звіту, `RETURN` виводить їх.

Результат: `101 батч, 1 000 209 рядків, 0 помилок, ~16 с`.

### Перевірка

```cypher
RETURN COUNT { (:User) }             AS users,
       COUNT { (:Movie) }            AS movies,
       COUNT { (:Genre) }            AS genres,
       COUNT { ()-[:RATED]->() }     AS ratings,
       COUNT { ()-[:HAS_GENRE]->() } AS has_genre;
```

Кількості збігаються з кількістю рядків у вихідних файлах. Скрипт запускав двічі — числа не змінились, тобто дублів немає.

![Кількості після завантаження](screenshots/03_counts.png)

---

## Частина 3 — Запити

### Запит 1. Трилери із середнім рейтингом > 4.0

```cypher
MATCH (:Genre {name: 'Thriller'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE avgRating > 4.0
RETURN m.title AS title, m.year AS year,
       round(avgRating, 2) AS avg_rating, numRatings AS num_ratings
ORDER BY avgRating DESC, numRatings DESC;
```

- Обхід починається з одного вузла `Genre` (індекс) і йде лише по трилерах та їхніх оцінках — решта бази не зачіпається.
- `WITH m, avg(...), count(...)` — групування: у Cypher немає `GROUP BY`, ключ групування — все, що стоїть у `WITH` без агрегатної функції (тут `m`).
- `WHERE` після `WITH` фільтрує вже пораховане середнє — аналог `HAVING` у SQL.
- Сортування за неокругленим середнім; при рівності — за кількістю оцінок.
- `num_ratings` виводжу, щоб було видно, на скількох оцінках базується середнє. Мінімум серед результатів — 43, тобто фільмів «з однією п'ятіркою» немає.

**Результат:** 52 фільми. Перші: A Close Shave (4.52), The Usual Suspects (4.52), Rear Window (4.48). «A Close Shave» — мультфільм, але в MovieLens має жанри `Animation|Comedy|Thriller`.

![Запит 1](screenshots/q1.png)

### Запит 2. Користувачі, які поставили 5 більш ніж 50 фільмам

```cypher
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fiveStarCount
WHERE fiveStarCount > 50
RETURN u.userId AS user_id, u.gender AS gender, u.age AS age,
       fiveStarCount AS five_star_count
ORDER BY five_star_count DESC;
```

- Перший `WHERE` (до `WITH`) фільтрує окремі ребра — лише п'ятірки.
- `WITH u, count(r)` — групування по користувачу.
- Другий `WHERE` (після `WITH`) фільтрує групи — аналог `HAVING`.
- `> 50`, а не `>= 50`, бо в умові «більш ніж 50».

**Результат:** 1 390 користувачів. Лідер — userId 4277 (571 п'ятірка).

![Запит 2](screenshots/q2.png)

### Запит 3. Фільми, які користувачі 1 і 2 обидва оцінили ≥ 4

```cypher
MATCH (u1:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: 2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.title AS title, m.year AS year,
       r1.rating AS user1_rating, r2.rating AS user2_rating
ORDER BY r1.rating + r2.rating DESC, title;
```

- Патерн має форму «V»: два користувачі по краях, спільний фільм `m` посередині. Оскільки змінна `m` одна для обох ребер, перетин множин фільмів виходить із самого патерну — без `JOIN`/`INTERSECT`.
- Neo4j знаходить користувача 1 за індексом, іде лише по його ~50 оцінках і для кожного фільму перевіряє ребро від користувача 2.
- Ребра мають різні змінні (`r1`, `r2`), бо це дві різні оцінки, і умова накладається на кожну окремо.

**Результат:** 6 фільмів; на першому місці One Flew Over the Cuckoo's Nest (5 і 5).

**Узагальнення на N користувачів.** Для 3 користувачів можна додати в `MATCH` через кому ще один патерн до того ж `m`. Для довільного N зручніше рахувати, скільки користувачів зі списку високо оцінили фільм:

```cypher
WITH [1, 2, 4169, 4277, 1680] AS ids
MATCH (u:User)-[r:RATED]->(m:Movie)
WHERE u.userId IN ids AND r.rating >= 4
WITH m, ids, count(DISTINCT u) AS fans
WHERE fans = size(ids)
RETURN m.title;
```

![Запит 3](screenshots/q3.png)

### Запит 4. Жанри зі стабільно високими оцінками

```cypher
MATCH (g:Genre)<-[:HAS_GENRE]-(:Movie)<-[r:RATED]-(:User)
WITH g,
     avg(r.rating)    AS avgRating,
     count(r)         AS numRatings,
     stDev(r.rating)  AS sd,
     sum(CASE WHEN r.rating >= 4 THEN 1 ELSE 0 END) AS highCount
RETURN g.name AS genre,
       round(avgRating, 3) AS avg_rating,
       numRatings AS num_ratings,
       round(sd, 3) AS std_dev,
       round(100.0 * highCount / numRatings, 1) AS pct_high
ORDER BY avgRating DESC;
```

- Групування по жанру — 18 рядків.
- «Стабільно» не можна оцінити лише середнім, тому додав:
  - `std_dev` — розкид оцінок: чим менший, тим одностайніші глядачі;
  - `pct_high` — частка оцінок 4–5 (`sum(CASE…)` — умовний підрахунок).
- `100.0`, а не `100` — щоб уникнути цілочисельного ділення.

**Результат:**

Найстабільніше високо оцінюють Film-Noir, Documentary і War: висока середня, найменший розкид. Масові жанри (Action, Sci-Fi, Children's, Horror) мають нижчі оцінки і більший розкид. Варто враховувати, що Documentary і Film-Noir мають значно менше оцінок, а їх дивляться переважно поціновувачі жанру.

Сума `num_ratings` по всіх жанрах — ~2.1 млн, а не 1 млн: фільм у середньому має 1.65 жанру, і його оцінка враховується в кожному з них.

![Запит 4](screenshots/q4.png)

### Запит 5. Рекомендації «користувачі зі схожими смаками також дивилися»

```cypher
MATCH (target:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND other <> target
WITH target, other, count(m) AS overlap
ORDER BY overlap DESC
LIMIT 20

MATCH (other)-[r:RATED]->(rec:Movie)
WHERE r.rating >= 4
  AND NOT (target)-[:RATED]->(rec)
WITH rec, count(other) AS recommenders, sum(overlap) AS score, avg(r.rating) AS avgRating
RETURN rec.title AS title, rec.year AS year, recommenders, score,
       round(avgRating, 2) AS avg_rating
ORDER BY score DESC, avg_rating DESC
LIMIT 10;
```

User-based колаборативна фільтрація у два етапи:

1. **Схожі користувачі.** V-патерн як у запиті 3, але другий користувач — будь-хто. `overlap` — кількість фільмів, які обидва оцінили ≥ 4. Беремо топ-20. `LIMIT` всередині запиту обмежує проміжний результат, а не фінальний вивід — без нього в рекомендації потрапили б тисячі користувачів з 1–2 спільними фільмами.
2. **Кандидати.** Фільми, які схожі користувачі оцінили ≥ 4, а `target` ще не оцінював. `NOT (target)-[:RATED]->(rec)` — перевірка відсутності патерну (аналог `NOT EXISTS` у SQL).
3. **Ранжування.** `score = sum(overlap)` — зважене голосування: голос дуже схожого користувача важить більше.

**Результат для userId 1:** It's a Wonderful Life, The Shawshank Redemption, Elizabeth, Willy Wonka, A Few Good Men, Forrest Gump… Серед улюблених фільмів користувача 1 — Toy Story, Dumbo, One Flew Over the Cuckoo's Nest, Dead Poets Society, тобто сімейне кіно і драми, і рекомендації відповідають цьому профілю.

Обмеження методу: `overlap` — абсолютна кількість, тому «схожими» частіше виявляються користувачі, які оцінили дуже багато фільмів. Краще було б нормувати схожість (наприклад, коефіцієнт Жаккара). Також метод схильний рекомендувати популярні фільми.

![Запит 5](screenshots/q5.png)

### Запит 6. Найкоротший ланцюжок між двома користувачами

```cypher
MATCH (a:User {userId: 1}), (b:User {userId: 2})
MATCH p = shortestPath((a)-[:RATED*..10]-(b))
RETURN [n IN nodes(p) | coalesce(n.title, 'User ' + toString(n.userId))] AS chain,
       length(p) AS hops;
```

- `p = shortestPath(...)` зберігає шлях у змінну.
- `[:RATED*..10]` — від 1 до 10 ребер `RATED` поспіль; верхня межа обмежує пошук.
- Без стрілки — напрямок ігнорується. Це обов'язково: шлях User → Movie ← User іде то за напрямком ребра, то проти.
- `[n IN nodes(p) | ...]` — list comprehension для читабельного виводу; `coalesce` бере `title` для фільму і `'User …'` для користувача.

**Результати:**

![Запит 6a](screenshots/q6a.png)
![Запит 6b](screenshots/q6b.png)

#### Що означає довжина шляху?

Граф двочастковий: `RATED` з'єднує лише User і Movie, тому вузли в шляху чергуються, і довжина шляху між двома користувачами завжди парна.

- **2** (U → M ← U) — обидва оцінили один і той самий фільм. Прямий зв'язок.
- **4** (U → M ← U' → M' ← U) — спільних фільмів немає, але є посередник U', який оцінив і фільм першого, і фільм другого. «Знайомий знайомого».
- **6** — потрібно два посередники. Користувачі з дуже різними смаками або з дуже малою кількістю оцінок.

Граф дуже «тісний»: з користувачем 1 мають хоча б один спільний фільм 5 899 з 6 039 інших користувачів (довжина 2), решта 140 — на відстані 4. Причина — популярні фільми (супервузли), які оцінили тисячі людей і які з'єднують майже всіх.

---

## Частина 4 — Супервузли

### Крок 1a. Топ вузлів за кількістю ребер

```cypher
MATCH (n)
WITH n, labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label, coalesce(n.title, n.name, 'User ' + toString(n.userId)) AS node, degree
ORDER BY degree DESC
LIMIT 20;
```

Увесь топ — фільми: American Beauty (3 430), Star Wars IV і V (по 2 995), Star Wars VI (2 888), Jurassic Park (2 675)…

![Топ за degree](screenshots/p4_1a_top.png)

### Крок 1b. Що вважати нормою — розподіл degree по лейблах

```cypher
MATCH (n)
WITH labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label, count(*) AS nodes, round(avg(degree), 1) AS avg_degree,
       percentileDisc(degree, 0.5) AS median,
       percentileDisc(degree, 0.99) AS p99,
       max(degree) AS max_degree
ORDER BY max_degree DESC;
```

American Beauty має в 31 раз більше ребер, ніж медіанний фільм. Середнє набагато більше медіани — розподіл з «довгим хвостом»: більшість вузлів мають мало ребер, а невелика кількість — дуже багато.

![Розподіл degree](screenshots/p4_1b_distribution.png)

### Крок 1c. Формальне правило: degree > середнє + 3σ

```cypher
MATCH (n)
WITH labels(n)[0] AS label, n, COUNT { (n)--() } AS degree
WITH label, collect({node: n, degree: degree}) AS rows,
     avg(degree) AS mu, stDev(degree) AS sd
UNWIND rows AS row
WITH label, mu, sd, row
WHERE row.degree > mu + 3 * sd
RETURN label, round(mu, 1) AS avg_degree, round(mu + 3 * sd, 1) AS threshold,
       count(*) AS supernodes, max(row.degree) AS max_degree
ORDER BY max_degree DESC;
```

`collect` зберігає окремі вузли разом з агрегатом по лейблу, `UNWIND` розгортає їх назад, щоб порівняти кожен з порогом.

![Аномальні вузли](screenshots/p4_1c_anomalies.png)

### Крок 1d. Жанри

```cypher
MATCH (g:Genre)
RETURN g.name AS genre,
       COUNT { (g)<-[:HAS_GENRE]-() } AS movies,
       COUNT { (g)<-[:HAS_GENRE]-()<-[:RATED]-() } AS ratings_behind
ORDER BY movies DESC;
```

![Жанри](screenshots/p4_1d_genres.png)

### Крок 2. Наскільки це повільніше — `PROFILE`

Однаковий запит «що ще оцінили глядачі цього фільму» від супервузла і від звичайного фільму:

```cypher
PROFILE
MATCH (m:Movie {movieId: 2858})<-[:RATED]-(u:User)-[:RATED]->(other:Movie)
RETURN other.title, count(u) AS c ORDER BY c DESC LIMIT 5;
```

| Старт | ребер `RATED` | db hits на `Expand` | db hits усього | час |
|---|---|---|---|---|
| American Beauty (movieId 2858) — супервузол | 3 430 | 3 431 | 2 159 204 | ~313 мс |
| Colonel Chabert, Le (movieId 389) — звичайний | 20 | 24 | 35 659 | ~9 мс |

![PROFILE супервузол](screenshots/p4_2_profile_super.png)
![PROFILE звичайний вузол](screenshots/p4_2_profile_regular.png)

### Відповіді на питання

**1. Які вузли виявилися супервузлами? Скільки в них зв'язків?**

- **Фільми** — 84 вузли понад поріг 1 398 ребер. Найбільші: American Beauty (3 430), Star Wars IV/V (2 995), Star Wars VI (2 888), Jurassic Park (2 675).
- **Користувачі** — 143 вузли понад поріг 744 ребра, максимум — 2 314 оцінок в одного користувача.
- **Жанри** — за прямими ребрами формально лише Drama (1 603 фільми). Але за кожним жанром стоять сотні тисяч оцінок: Drama — 354 529, Comedy — 356 580. Будь-який запит, що йде через жанр до оцінок, проходить третину бази. Тобто жанри — супервузли в сенсі «скільки даних за ними стоїть».

**2. Чому запит через такий вузол повільніший, хоча індекси ті самі?**

Індекс прискорює лише пошук стартового вузла — і для American Beauty, і для Colonel Chabert це однаково швидко. Далі запит обходить ребра, і тут індекс не допомагає: Neo4j має пройти кожне з 3 430 ребер, а на другому кроці — всі ребра кожного з 3 430 глядачів. Обсяг роботи залежить не від розміру бази, а від кількості ребер, які доводиться пройти, і для супервузла він зростає мультиплікативно з кожним кроком. Звідси 2.16 млн db hits проти 35.7 тис. — у 60 разів більше.

**3. Яку стратегію застосувати для цього датасету?**

- **Жанри — замінити вузли на лейбли** (`(:Movie:Thriller)`) або принаймні дублювати жанр як лейбл. Жанрів лише 18, і вони практично не змінюються. Запит «всі трилери» тоді йде по індексу лейбла і не проходить через вузол-хаб. Вузли `Genre` можна залишити для аналітики.
- **Попередня агрегація.** Зберігати `avgRating` і `numRatings` як властивості `Movie`, оновлювати при додаванні оцінки. Запит 1 тоді не перебирає 190 тис. оцінок трилерів, а читає 492 властивості.
- **Відсікати супервузли в обходах.** У рекомендаціях American Beauty або Star Wars нічого не кажуть про індивідуальний смак, бо їх оцінили всі. Їх варто виключати при пошуку схожих користувачів (`WHERE COUNT { (m)<-[:RATED]-() } < 1500`) — це і швидше, і точніше.
- **Розділення ребер за типом**, наприклад `RATED_HIGH` для оцінок 4–5. Запити 3 і 5 працюють лише з високими оцінками і тоді не проходили б решту ребер.

---

## Частина 6 — Аналіз і висновки

### 1. Граф vs SQL

Запити 1, 2 і 4 у SQL пишуться так само просто: це `JOIN` двох-трьох таблиць і `GROUP BY … HAVING`. Перевага графа починається там, де запит — це обхід зв'язків.

**Запит 3** у SQL потребує self-join таблиці `ratings`:

```sql
SELECT m.title, r1.rating, r2.rating
FROM ratings r1
JOIN ratings r2 ON r2.movie_id = r1.movie_id
JOIN movies  m  ON m.movie_id  = r1.movie_id
WHERE r1.user_id = 1 AND r2.user_id = 2
  AND r1.rating >= 4 AND r2.rating >= 4;
```

Ще читабельно, але для N користувачів — N self-join-ів.

**Запит 5** — три копії таблиці `ratings`, CTE і `NOT EXISTS`:

```sql
WITH similar AS (
  SELECT r2.user_id AS other, COUNT(*) AS overlap
  FROM ratings r1
  JOIN ratings r2 ON r2.movie_id = r1.movie_id AND r2.user_id <> r1.user_id
  WHERE r1.user_id = 1 AND r1.rating >= 4 AND r2.rating >= 4
  GROUP BY r2.user_id
  ORDER BY overlap DESC
  LIMIT 20
)
SELECT m.title, COUNT(*) AS recommenders, SUM(s.overlap) AS score
FROM similar s
JOIN ratings r ON r.user_id = s.other AND r.rating >= 4
JOIN movies  m ON m.movie_id = r.movie_id
WHERE NOT EXISTS (SELECT 1 FROM ratings x WHERE x.user_id = 1 AND x.movie_id = r.movie_id)
GROUP BY m.title
ORDER BY score DESC
LIMIT 10;
```

Написати можна, але логіку «від мене → через фільми → до схожих людей → до їхніх фільмів» у SQL треба вручну розкласти на join-и. У Cypher вона читається безпосередньо з патерну. Крім того, кожен `JOIN` — це пошук по індексу B-дерева, а в графі перехід по ребру — це пряме посилання від вузла до сусідів (index-free adjacency).

**Запит 6** у SQL без рекурсії неможливий, бо довжина шляху заздалегідь невідома. Потрібен рекурсивний CTE:

```sql
WITH RECURSIVE path(user_id, depth, visited) AS (
  SELECT 1, 0, ARRAY[1]
  UNION ALL
  SELECT r2.user_id, p.depth + 1, p.visited || r2.user_id
  FROM path p
  JOIN ratings r1 ON r1.user_id = p.user_id
  JOIN ratings r2 ON r2.movie_id = r1.movie_id
  WHERE r2.user_id <> ALL(p.visited) AND p.depth < 3
)
SELECT MIN(depth) * 2 AS hops FROM path WHERE user_id = 2133;
```

На кожному рівні рекурсії кожен користувач розгортається в усіх користувачів, які оцінили хоча б один спільний фільм: це мільйони рядків уже на другому рівні, без раннього зупину при знаходженні цілі і без двостороннього пошуку. `shortestPath` у Neo4j робить двосторонній BFS і зупиняється, щойно знаходить шлях.

### 2. Де граф програє

- **Агрегація по всій базі** (запити 2 і 4) — граф не дає переваги, бо потрібно пройти всі оцінки. Колонкова СУБД (ClickHouse) або навіть PostgreSQL зробили б `GROUP BY` по таблиці з мільйоном рядків швидше: вони читають лише потрібні колонки підряд, а Neo4j проходить ребро за ребром.
- **Звіти і BI** — «середній рейтинг по роках і жанрах», «динаміка оцінок за місяцями». Це класичні OLAP-запити, і для них є SQL, віконні функції, готові інструменти візуалізації.
- **Експорт і масові операції** — вивантажити всі оцінки в CSV, перерахувати властивість для всіх фільмів. У SQL це один `COPY`/`UPDATE`; у Neo4j — батчі через APOC.
- **Обсяг зберігання** — ребро в Neo4j зберігає вказівники на обидва вузли і на сусідні ребра, тому мільйон оцінок займає більше місця, ніж таблиця з чотирма цілими колонками.

### 3. Покращення схеми

- **Запит 1 (трилери з рейтингом > 4.0)** — зберігати на вузлі `Movie` попередньо пораховані `avgRating` і `numRatings`, додати індекс на `avgRating`. Плюс жанр як лейбл: `MATCH (m:Movie:Thriller) WHERE m.avgRating > 4.0` — пошук по індексу без обходу ~190 тис. ребер.
- **Запит 5 (рекомендації)** — матеріалізувати схожість користувачів окремими ребрами `(:User)-[:SIMILAR {score}]->(:User)` і періодично перераховувати. Перший етап запиту (найдорожчий) замінюється на читання 20 готових ребер.
- **Запити 3 і 5 (фільтр rating ≥ 4)** — окремий тип ребра `RATED_HIGH` для оцінок 4–5 (або додатково до `RATED`). Обхід тоді торкається лише потрібних ребер, без перевірки властивості на кожному.
- **Запит 4 (жанри)** — зберігати агрегати на вузлі `Genre` (`avgRating`, `numRatings`), щоб не проходити 2.1 млн шляхів жанр → фільм → оцінка.
