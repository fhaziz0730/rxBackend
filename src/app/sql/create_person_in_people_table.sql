INSERT INTO people (name, fav_color)
VALUES ($1, $2)
RETURNING id
