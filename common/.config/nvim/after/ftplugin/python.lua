local function python_for_file(file)
    if vim.env.VIRTUAL_ENV and vim.env.VIRTUAL_ENV ~= "" then
        local python = vim.env.VIRTUAL_ENV .. "/bin/python"
        if vim.fn.executable(python) == 1 then
            return python
        end
    end

    for dir in vim.fs.parents(file) do
        local python = dir .. "/.venv/bin/python"
        if vim.fn.executable(python) == 1 then
            return python
        end
    end

    return vim.fn.expand("~/.cache/scratch/.venv/bin/python")
end

local function run_current_file()
    local file = vim.api.nvim_buf_get_name(0)
    if file == "" then
        vim.notify("Cannot run an unnamed Python buffer", vim.log.levels.WARN)
        return
    end

    local python = python_for_file(file)
    if vim.fn.executable(python) ~= 1 then
        vim.notify("Shared Python environment missing; run py once to initialize it", vim.log.levels.ERROR)
        return
    end

    vim.cmd.update()

    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    local width = math.floor(vim.o.columns * 0.8)
    local height = math.floor(vim.o.lines * 0.8)
    vim.api.nvim_open_win(buf, true, {
        relative = "editor",
        width = width,
        height = height,
        row = math.floor((vim.o.lines - height) / 2),
        col = math.floor((vim.o.columns - width) / 2),
        style = "minimal",
        border = "rounded",
        title = " Python: " .. vim.fs.basename(file) .. " ",
        title_pos = "center",
    })

    local bin = vim.fs.dirname(python)
    local ok, job = pcall(vim.fn.jobstart, { python, "-u", file }, {
        term = true,
        env = {
            PATH = bin .. ":" .. vim.env.PATH,
            VIRTUAL_ENV = vim.fs.dirname(bin),
        },
    })
    if not ok or job <= 0 then
        vim.api.nvim_buf_delete(buf, { force = true })
        vim.notify("Could not start Python: " .. tostring(job), vim.log.levels.ERROR)
        return
    end

    vim.keymap.set("n", "q", function()
        vim.api.nvim_buf_delete(buf, { force = true })
    end, { buffer = buf, silent = true, nowait = true, desc = "Close Python output" })
end

vim.api.nvim_buf_create_user_command(0, "PythonRun", run_current_file, {
    desc = "Run current Python file",
})

vim.keymap.set({ "n", "x" }, "<leader>m", run_current_file, { buffer = true, desc = "python run" })

vim.b.undo_ftplugin = (vim.b.undo_ftplugin and vim.b.undo_ftplugin .. "|" or "")
    .. "silent! delcommand -buffer PythonRun|silent! nunmap <buffer> <leader>m|silent! xunmap <buffer> <leader>m"
