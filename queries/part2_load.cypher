// =====================================================================
// Part 2 — Loading MovieLens 1M into Neo4j
// =====================================================================

CREATE CONSTRAINT user_id IF NOT EXISTS
FOR (u:User) REQUIRE u.userId IS UNIQUE;

CREATE CONSTRAINT movie_id IF NOT EXISTS
FOR (m:Movie) REQUIRE m.movieId IS UNIQUE;

CREATE CONSTRAINT genre_name IF NOT EXISTS
FOR (g:Genre) REQUIRE g.name IS UNIQUE;


// ---------------------------------------------------------------------
// 1. Users
// ---------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender     = row.gender,
    u.age        = toInteger(row.age),
    u.occupation = toInteger(row.occupation);


// ---------------------------------------------------------------------
// 2. Movies
// ---------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
WITH row, trim(row.title) AS fullTitle
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = trim(substring(fullTitle, 0, size(fullTitle) - 6)),
    m.year  = toInteger(substring(fullTitle, size(fullTitle) - 5, 4));


// ---------------------------------------------------------------------
// 3. Genres
// ---------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MATCH (m:Movie {movieId: toInteger(row.movieId)})
UNWIND split(row.genres, '|') AS genreName
MERGE (g:Genre {name: genreName})
MERGE (m)-[:HAS_GENRE]->(g);


// ---------------------------------------------------------------------
// 4. Indexes
// ---------------------------------------------------------------------
CREATE INDEX movie_title IF NOT EXISTS
FOR (m:Movie) ON (m.title);

SHOW INDEXES YIELD name, type, labelsOrTypes, properties, state;


// ---------------------------------------------------------------------
// 5. Ratings: (User)-[:RATED {rating, timestamp}]->(Movie)
// ---------------------------------------------------------------------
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


// ---------------------------------------------------------------------
// 6. Check
// ---------------------------------------------------------------------
MATCH (u:User) RETURN count(u) AS users;
MATCH (m:Movie) RETURN count(m) AS movies;
MATCH ()-[r:RATED]->() RETURN count(r) AS ratings;
