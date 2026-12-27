-- Example ~/.config/rex/init.lua. Keep t3/ beside this file.
require("t3.rex").setup {
  board = true,
  -- Set writes = true here to enable interactive thread commands for this server.
  base_url = os.getenv("T3_HTTP_URL"),
  token = os.getenv("T3_ENVIRONMENT_TOKEN"),
}

rex.bind("cmd+shift+e", "t3_environment_id")
rex.bind("cmd+shift+j", "t3_projects")
rex.bind("cmd+shift+b", "t3_board")
