-- Use Rex's built-in picker until Lua can show native host icons and activity.
-- require("session_picker")
require("keys")

rex.set("resume.trust.nvim", {
	command = { "nvim", "-S", rex.match.under("~/.local/state/nvim/sessions") },
})

rex.set("resume.trust.lazygit", {
	command = { "lazygit" },
	flags = { ["-ucd"] = { "keep", values = 1 } },
	detect = true,
})
