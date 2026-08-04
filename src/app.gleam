import app/router
import app/web
import dot_env as dot
import dot_env/env
import gleam/erlang/process
import gleam/option
import gleam/otp/static_supervisor as supervisor
import mist
import pog
import wisp
import wisp/wisp_mist

pub const data_directory = "tmp/data"

pub fn main() {
  dot.new()
  |> dot.set_path(".env")
  |> dot.set_debug(False)
  |> dot.load

  let db_password = env.get_string("POSTGRES_PASSWORD")
  wisp.configure_logger()
  let secret_key_base = wisp.random_string(64)

  // A database creation is created here, when the program starts.
  // This connection is used by all requests.
  let pool_name = process.new_name("db_pool")
  let pool_child =
    pog.default_config(pool_name)
    |> pog.host("localhost")
    |> pog.database("rxBackend")
    |> pog.password(option.from_result(db_password))
    |> pog.pool_size(15)
    |> pog.supervised

  // A context is constructed to hold the database connection.
  let context = web.Context(db: pog.named_connection(pool_name))

  // The handle_request function is partially applied with the context to make
  // the request handler function that only takes a request.
  let handler = router.handle_request(_, context)

  let web_child =
    handler
    |> wisp_mist.handler(secret_key_base)
    |> mist.new
    |> mist.port(8000)
    |> mist.supervised

  let assert Ok(_) =
    supervisor.new(supervisor.RestForOne)
    |> supervisor.add(pool_child)
    |> supervisor.add(web_child)
    |> supervisor.start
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
