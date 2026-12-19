// =====================================================================
// Part 4 — Supernodes
// =====================================================================


// ---------------------------------------------------------------------
// Step 1a. Top-20 nodes by degree
// ---------------------------------------------------------------------
MATCH (n)
WITH n, labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label,
       coalesce(n.title, n.name, 'User ' + toString(n.userId)) AS node,
       degree
ORDER BY degree DESC
LIMIT 20;


// ---------------------------------------------------------------------
// Step 1b. Degree distribution per label
// ---------------------------------------------------------------------
MATCH (n)
WITH labels(n)[0] AS label, COUNT { (n)--() } AS degree
RETURN label,
       count(*)                        AS nodes,
       round(avg(degree), 1)           AS avg_degree,
       percentileDisc(degree, 0.5)     AS median,
       percentileDisc(degree, 0.99)    AS p99,
       max(degree)                     AS max_degree
ORDER BY max_degree DESC;


// ---------------------------------------------------------------------
// Step 1c. "Anomalous" = degree > mean + 3 * stdDev within its label
// ---------------------------------------------------------------------
MATCH (n)
WITH labels(n)[0] AS label, n, COUNT { (n)--() } AS degree
WITH label, collect({node: n, degree: degree}) AS rows,
     avg(degree) AS mu, stDev(degree) AS sd
UNWIND rows AS row
WITH label, mu, sd, row
WHERE row.degree > mu + 3 * sd
RETURN label,
       round(mu, 1)          AS avg_degree,
       round(mu + 3 * sd, 1) AS threshold,
       count(*)              AS supernodes,
       max(row.degree)       AS max_degree
ORDER BY max_degree DESC;


// ---------------------------------------------------------------------
// Step 1d. Genre nodes: direct degree and how many ratings sit behind
//          them (what a query through a genre actually has to touch)
// ---------------------------------------------------------------------
MATCH (g:Genre)
RETURN g.name                                          AS genre,
       COUNT { (g)<-[:HAS_GENRE]-() }                  AS movies,
       COUNT { (g)<-[:HAS_GENRE]-()<-[:RATED]-() }     AS ratings_behind
ORDER BY movies DESC;


// ---------------------------------------------------------------------
// Step 2. Why it is slow: the same 2-hop query from a supernode
//         ("American Beauty", 3 430 ratings) vs a regular movie
//         ("Colonel Chabert, Le", 20 ratings). Compare db hits.
// ---------------------------------------------------------------------
PROFILE
MATCH (m:Movie {movieId: 2858})<-[:RATED]-(u:User)-[:RATED]->(other:Movie)
RETURN other.title, count(u) AS c
ORDER BY c DESC
LIMIT 5;

PROFILE
MATCH (m:Movie {movieId: 389})<-[:RATED]-(u:User)-[:RATED]->(other:Movie)
RETURN other.title, count(u) AS c
ORDER BY c DESC
LIMIT 5;
