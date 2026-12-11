local lazy = require("config.lazy")

local explorer_min_width = 20
local explorer_max_width = 40

local codediff_config = {
	highlights = {
		line_insert = "DiffAdd", -- Line-level insertions
		line_delete = "DiffDelete", -- Line-level deletions
	},
	-- File explorer
	explorer = {
		view_mode = "tree",
		width = explorer_max_width,
	},
	-- Keymaps in diff view
	keymaps = {
		view = {
			quit = "q", -- Close diff tab
			toggle_explorer = "<leader>e", -- Toggle explorer visibility (explorer mode only)
			focus_explorer = "<leader>b", -- default overlaps with above keymap
			next_hunk = "]h", -- Jump to next change
			prev_hunk = "[h", -- Jump to previous change
			next_file = "]f", -- Next file in explorer mode
			prev_file = "[f", -- Previous file in explorer mode
		},
		explorer = {
			select = "<CR>", -- Open diff for selected file
			hover = "K", -- Show file diff preview
			refresh = "R", -- Refresh git status
		},
	},
}

local load_codediff = lazy.once("codediff", function()
	lazy.packadd("codediff.nvim")
	lazy.del_user_command("VscodeDiff")

	-- CodeDiff's unscoped foldminlines writes can refresh stale Tree-sitter fold entries.
	package.preload["codediff.ui.view.compact"] = function()
		local path = vim.api.nvim_get_runtime_file("lua/codediff/ui/view/compact.lua", false)[1]
		local file = assert(io.open(path, "r"))
		local source = file:read("*a")
		file:close()
		source = source:gsub("(vim%.wo%[[%w_.]+%])%.foldminlines(%s*=)", "%1[0].foldminlines%2")
		return assert(loadstring(source, "@" .. path))()
	end

	-- Apply config without requiring codediff.ui, which loads the heavy diff UI stack.
	require("codediff.config").setup(codediff_config)
	require("codediff.ui.highlights").setup()
end)

lazy.on_cmd("CodeDiff", load_codediff)

local function fit_explorer(tabpage)
	local lifecycle = require("codediff.ui.lifecycle")
	if lifecycle.get_panel_name(tabpage) ~= "explorer" then
		return
	end

	local explorer = lifecycle.get_panel_view(tabpage)
	if not explorer or not explorer.winid or not vim.api.nvim_win_is_valid(explorer.winid) then
		return
	end

	local max_line_width = 0
	local status_margin = codediff_config.explorer.status_right_margin or 1
	local lines = vim.api.nvim_buf_get_lines(explorer.bufnr, 0, -1, false)

	for line_number, line in ipairs(lines) do
		local rendered = line:gsub("%s+$", "")
		local node = explorer.tree:get_node(line_number)
		local status = node and node.data and node.data.status_symbol

		if status and status ~= "" then
			local content = rendered:match("^(.-)%s+" .. vim.pesc(status) .. "$")
			if content then
				rendered = content .. "  " .. status .. string.rep(" ", status_margin)
			end
		end

		max_line_width = math.max(max_line_width, vim.fn.strdisplaywidth(rendered))
	end

	local width = math.max(explorer_min_width, math.min(explorer_max_width, max_line_width + 1))
	local config = require("codediff.config")
	config.options.explorer.width = width
	explorer.split._size = width
	vim.api.nvim_win_set_width(explorer.winid, width)
	explorer.tree:render()
end

local function step_history_commit(direction)
	local tabpage = vim.api.nvim_get_current_tabpage()
	local lifecycle = require("codediff.ui.lifecycle")
	local history = lifecycle.get_panel_view(tabpage)
	if history.is_single_file_mode then
		local codediff = require("codediff")
		if direction > 0 then
			codediff.next_file()
		else
			codediff.prev_file()
		end
		return
	end

	local commits = history.data.commits
	local current = direction > 0 and 0 or #commits + 1
	for index, commit in ipairs(commits) do
		if commit.hash == history.data.current_commit then
			current = index
			break
		end
	end

	for index = current + direction, direction > 0 and #commits or 1, direction do
		local commit = commits[index]
		if commit.files_changed > 0 then
			local node = history.tree:get_node("commit:" .. commit.hash)
			local selection = history.data.current_selection
			history.load_commit_files(node, function(err)
				if err or lifecycle.get_panel_view(tabpage) ~= history or history.data.current_selection ~= selection then
					return
				end
				local file = history.data.files[commit.hash][1]
				if file then
					history.on_file_select(vim.tbl_extend("force", file, {
						commit_hash = commit.hash,
						git_root = history.data.git_root,
					}))
					if history.winid and vim.api.nvim_win_is_valid(history.winid) then
						vim.api.nvim_win_set_cursor(history.winid, { node._line, 0 })
					end
				end
			end)
			return
		end
	end

	vim.notify(direction > 0 and "No later commit in this view" or "No earlier commit in this view")
end

local function set_history_keymaps(tabpage)
	local lifecycle = require("codediff.ui.lifecycle")
	local session = lifecycle.get_session(tabpage)
	local history = lifecycle.get_panel_view(tabpage)
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
		if win == session.original_win or win == session.modified_win or win == history.winid then
			local buf = vim.api.nvim_win_get_buf(win)
			lifecycle.set_buf_keymap(tabpage, buf, "n", codediff_config.keymaps.view.toggle_explorer, function()
				require("codediff.ui.history").toggle_visibility(history)
			end, { desc = "Toggle commit history panel", nowait = true })
			lifecycle.set_buf_keymap(tabpage, buf, "n", "]c", function()
				step_history_commit(1)
			end, { desc = "Next commit", nowait = true })
			lifecycle.set_buf_keymap(tabpage, buf, "n", "[c", function()
				step_history_commit(-1)
			end, { desc = "Previous commit", nowait = true })
		end
	end
end

local codediff_ui_group = vim.api.nvim_create_augroup("CodeDiffUi", { clear = true })

vim.api.nvim_create_autocmd("BufWinEnter", {
	group = codediff_ui_group,
	callback = function()
		local lifecycle = package.loaded["codediff.ui.lifecycle"]
		local tabpage = vim.api.nvim_get_current_tabpage()
		if lifecycle and lifecycle.get_panel_name(tabpage) == "history" then
			-- CodeDiff switches buffers inside the diff windows when a file opens.
			vim.schedule(function()
				if lifecycle.get_panel_name(tabpage) == "history" then
					set_history_keymaps(tabpage)
				end
			end)
		end
	end,
})

vim.api.nvim_create_autocmd("User", {
	group = codediff_ui_group,
	pattern = "CodeDiffOpen",
	callback = function(event)
		local tabpage = event.data and event.data.tabpage or vim.api.nvim_get_current_tabpage()

		if event.data and event.data.mode == "history" then
			set_history_keymaps(tabpage)
			return
		end

		for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
			local bufnr = vim.api.nvim_win_get_buf(win)

			if vim.bo[bufnr].filetype == "codediff-explorer" then
				vim.wo[win].statuscolumn = ""
			end
		end

		fit_explorer(tabpage)
		vim.cmd("redraw")
	end,
})

vim.api.nvim_create_autocmd("User", {
	group = codediff_ui_group,
	pattern = "CodeDiffClose",
	callback = function()
		require("codediff.config").options.explorer.width = explorer_max_width
	end,
})

-- Standalone diffs replace the startup tab and quit only when no other tabs remain.
vim.api.nvim_create_user_command("CodeDiffStandalone", function(opts)
	local group = vim.api.nvim_create_augroup("CodeDiffStandalone", { clear = true })
	local startup_tab = vim.api.nvim_get_current_tabpage()

	-- CodeDiff creates its tab asynchronously, after loading the git status.
	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = "CodeDiffOpen",
		once = true,
		callback = function(event)
			local diff_tab = event.data.tabpage
			vim.schedule(function()
				if not vim.api.nvim_tabpage_is_valid(diff_tab) then
					return
				end

				if startup_tab ~= diff_tab and vim.api.nvim_tabpage_is_valid(startup_tab) then
					local wins = vim.api.nvim_tabpage_list_wins(startup_tab)
					local buf = vim.api.nvim_win_get_buf(wins[1])
					if
						#wins == 1
						and vim.api.nvim_buf_get_name(buf) == ""
						and vim.bo[buf].buftype == ""
						and not vim.bo[buf].modified
						and vim.api.nvim_buf_line_count(buf) == 1
						and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
					then
						vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(startup_tab))
					end
				end

				local session = require("codediff.ui.lifecycle").get_session(diff_tab)
				session.exit_on_close = #vim.api.nvim_list_tabpages() == 1
				vim.api.nvim_create_autocmd({ "TabEnter", "TabClosed" }, {
					group = group,
					callback = function()
						if not vim.api.nvim_tabpage_is_valid(diff_tab) then
							return true
						end
						session.exit_on_close = #vim.api.nvim_list_tabpages() == 1
					end,
				})
			end)
		end,
	})

	load_codediff()
	vim.api.nvim_cmd({ cmd = "CodeDiff", args = opts.fargs }, {})
end, { nargs = "*", desc = "Open CodeDiff as a standalone session" })
