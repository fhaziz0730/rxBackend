import gleam/list
import gleam/int
import gleam/option
import gleeunit
import app/router
import app/web.{type Context}
import app/web/people.{Person}
import gleam/erlang/process
import gleam/http
import gleam/json
import gleam/otp/static_supervisor as supervisor
import pog
import wisp/simulate
import gleam/dynamic/decode
import dot_env as dot
import dot_env/env

pub fn main() {
  gleeunit.main()
}
fn with_context(testcase: fn(Context) -> t) -> t {
  // Create a new database connection for this test
  dot.new()
  |> dot.set_path(".env")
  |> dot.set_debug(False)
  |> dot.load
  let pool_name = process.new_name("db_pool")
  let db_password = env.get_string("POSTGRES_PASSWORD")

  let pool_child =
    pog.default_config(pool_name)
    |> pog.host("localhost")
    |> pog.database("rxBackend")
    |> pog.password(option.from_result(db_password))
    |> pog.pool_size(15)
    |> pog.supervised
  let context = web.Context(db: pog.named_connection(pool_name))
  let assert Ok(_) =
    supervisor.new(supervisor.RestForOne)
    |> supervisor.add(pool_child)
    |> supervisor.start
    let assert Ok(_) =
      pog.query(
        "DROP TABLE IF EXISTS people",
      )
      |> pog.execute(context.db)
  let assert Ok(_) =
    pog.query(
      "CREATE TABLE IF NOT EXISTS people (
            id BIGSERIAL PRIMARY KEY,
            name TEXT NOT NULL,
            fav_color TEXT NOT NULL
          )",
    )
    |> pog.execute(context.db)
  // Run the test with the context
  testcase(context)
}

pub fn get_unknown_test() {
  use ctx <- with_context
  let request = simulate.browser_request(http.Get, "/")
  let response = router.handle_request(request, ctx)

  assert response.status == 404
}

pub fn list_people_test() {
  use ctx <- with_context

  let response =
    router.handle_request(simulate.browser_request(http.Get, "/people"), ctx)
  assert response.status == 200
  assert response.headers
    == [#("content-type", "application/json; charset=utf-8")]

  assert // Initially there are no people in the database
    simulate.read_body(response) == "{\"people\":[]}"

  // Create a new person
  let assert Ok(id) = people.save_to_database(ctx.db, Person("Jane", "Red"))

  // The id of the new person is listed by the API
  let response =
    router.handle_request(simulate.browser_request(http.Get, "/people"), ctx)
  assert simulate.read_body(response)
    == "{\"people\":[{\"id\":\"" <> id <> "\"}]}"
}

pub fn create_person_test() {
  use ctx <- with_context
  let json =
    json.object([
      #("name", json.string("Lucy")),
      #("favourite-colour", json.string("Pink")),
    ])
  let request =
    simulate.request(http.Post, "/people")
    |> simulate.json_body(json)
  let response = router.handle_request(request, ctx)

  assert response.status == 201

  // The request created a new person in the database
  let assert Ok([id]) = list(ctx.db)

  assert simulate.read_body(response) == "{\"id\":\"" <> id <> "\"}"
}

pub fn create_person_missing_parameters_test() {
  use ctx <- with_context
  let json = json.object([#("name", json.string("Lucy"))])
  let request =
    simulate.request(http.Post, "/people")
    |> simulate.json_body(json)
  let response = router.handle_request(request, ctx)

  assert response.status == 422

  // Nothing was created in the database
  let assert Ok([]) = list(ctx.db)
}

pub fn read_person_test() {
  use ctx <- with_context
  let assert Ok(id) = people.save_to_database(ctx.db, Person("Jane", "Red"))
  let request = simulate.browser_request(http.Get, "/people/" <> id)
  let response = router.handle_request(request, ctx)

  assert response.status == 200

  assert simulate.read_body(response)
    == "{\"id\":\""
    <> id
    <> "\",\"name\":\"Jane\",\"favourite-colour\":\"Red\"}"
}

pub fn list(db: pog.Connection) -> Result(List(String), Nil) {
  let sql_query =
    "
    select
      id
    from
      people"

  // This is the decoder for the value returned by the query
  let row_decoder = {
    use id <- decode.field(0, decode.int)
    decode.success(id)
  }

  // Run the query against the PostgreSQL database
  // The int `1` is given as a parameter
  let assert Ok(data) =
    pog.query(sql_query)
    |> pog.returning(row_decoder)
    |> pog.execute(db)

    Ok(list.map(data.rows, fn(x) { int.to_string(x)}))
}
