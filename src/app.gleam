import app/router
import app/web
import dot_env as dot
import dot_env/env
import gleam/erlang/process
import gleam/otp/static_supervisor as supervisor
import mist
import pog
import wisp
import wisp/wisp_mist

pub fn main() {
  wisp.configure_logger()
  let secret_key_base = wisp.random_string(64)

  dot.new()
  |> dot.set_path(".env")
  |> dot.set_debug(False)
  |> dot.load

  // A database creation is created here, when the program starts.
  // This connection is used by all requests.
  let pool_name = process.new_name("db_pool")
  let database_url = env.get_string("DATABASE_URL")
  let assert Ok(url) = database_url
  let assert Ok(config) = pog.url_config(pool_name, url)
  let pool_child =
    config
    |> pog.ssl(pog.SslVerified)
    |> pog.pool_size(15)
    |> pog.supervised

  // A context is constructed to hold the database connection.
  let context = web.Context(db: pog.named_connection(pool_name))

  // The handle_request function is partially applied with the context to make
  // the request handler function that only takes a request.
  let handler = router.handle_request(_, context)
  //The web child is created here
  let web_child =
    handler
    |> wisp_mist.handler(secret_key_base)
    |> mist.new
    |> mist.port(8000)
    |> mist.supervised
  // The supervisor starts the db and web child processes together
  let assert Ok(_) =
    supervisor.new(supervisor.RestForOne)
    |> supervisor.add(pool_child)
    |> supervisor.add(web_child)
    |> supervisor.start

  //We create a people table in the db if it is not created yet
  let assert Ok(_) =
    pog.query(
      "CREATE TABLE IF NOT EXISTS people (
          id BIGSERIAL PRIMARY KEY,
          name TEXT NOT NULL,
          fav_color TEXT NOT NULL
        )",
    )
    |> pog.execute(context.db)
  process.sleep_forever()
}
