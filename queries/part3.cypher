// =====================================================================
// Part 3 — Queries
// =====================================================================


// ---------------------------------------------------------------------
// Query 1. Thriller movies with average rating > 4.0
// ---------------------------------------------------------------------
MATCH (:Genre {name: 'Thriller'})<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH m, avg(r.rating) AS avgRating, count(r) AS numRatings
WHERE avgRating > 4.0
RETURN m.title                AS title,
       m.year                 AS year,
       round(avgRating, 2)    AS avg_rating,
       numRatings             AS num_ratings
ORDER BY avgRating DESC, numRatings DESC;


// ---------------------------------------------------------------------
// Query 2. Users who gave a 5 to more than 50 movies
// ---------------------------------------------------------------------
MATCH (u:User)-[r:RATED]->(:Movie)
WHERE r.rating = 5
WITH u, count(r) AS fiveStarCount
WHERE fiveStarCount > 50
RETURN u.userId       AS user_id,
       u.gender       AS gender,
       u.age          AS age,
       fiveStarCount  AS five_star_count
ORDER BY five_star_count DESC;


// ---------------------------------------------------------------------
// Query 3. Movies that both user 1 and user 2 rated high (>= 4)
// ---------------------------------------------------------------------
MATCH (u1:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: 2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.title    AS title,
       m.year     AS year,
       r1.rating  AS user1_rating,
       r2.rating  AS user2_rating
ORDER BY r1.rating + r2.rating DESC, title;


// ---------------------------------------------------------------------
// Query 4. Genres whose movies consistently get high ratings
// ---------------------------------------------------------------------
MATCH (g:Genre)<-[:HAS_GENRE]-(:Movie)<-[r:RATED]-(:User)
WITH g,
     avg(r.rating)    AS avgRating,
     count(r)         AS numRatings,
     stDev(r.rating)  AS sd,
     sum(CASE WHEN r.rating >= 4 THEN 1 ELSE 0 END) AS highCount
RETURN g.name                                   AS genre,
       round(avgRating, 3)                      AS avg_rating,
       numRatings                               AS num_ratings,
       round(sd, 3)                             AS std_dev,
       round(100.0 * highCount / numRatings, 1) AS pct_high
ORDER BY avgRating DESC;


// ---------------------------------------------------------------------
// Query 5. Recommendations: "users with similar taste also liked"
// ---------------------------------------------------------------------
MATCH (target:User {userId: 1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(other:User)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND other <> target
WITH target, other, count(m) AS overlap
ORDER BY overlap DESC
LIMIT 20

MATCH (other)-[r:RATED]->(rec:Movie)
WHERE r.rating >= 4
  AND NOT (target)-[:RATED]->(rec)
WITH rec,
     count(other)  AS recommenders,
     sum(overlap)  AS score,
     avg(r.rating) AS avgRating
RETURN rec.title             AS title,
       rec.year              AS year,
       recommenders,
       score,
       round(avgRating, 2)   AS avg_rating
ORDER BY score DESC, avg_rating DESC
LIMIT 10;


// ---------------------------------------------------------------------
// Query 6. Shortest chain between two users through shared movies
// ---------------------------------------------------------------------
// 6a. Users 1 and 2 (they share movies -> length 2)
MATCH (a:User {userId: 1}), (b:User {userId: 2})
MATCH p = shortestPath((a)-[:RATED*..10]-(b))
RETURN [n IN nodes(p) | coalesce(n.title, 'User ' + toString(n.userId))] AS chain,
       length(p) AS hops;

// 6b. Users 1 and 2133 (no movie in common -> length 4)
MATCH (a:User {userId: 1}), (b:User {userId: 2133})
MATCH p = shortestPath((a)-[:RATED*..10]-(b))
RETURN [n IN nodes(p) | coalesce(n.title, 'User ' + toString(n.userId))] AS chain,
       length(p) AS hops;
