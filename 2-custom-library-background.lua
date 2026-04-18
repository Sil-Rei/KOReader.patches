-- Library background for the cover browser.
-- Hook approach stolen from: https://github.com/Euphoriyy/appearance.koplugin


local userpatch    = require("userpatch")
local logger       = require("logger")

local SETTINGS_KEY = "library_bg_path"
local STRETCH_KEY  = "library_bg_stretch"       -- default: true
local INVERT_KEY   = "library_bg_invert_nm"     -- default: false (keep as-is)
local OFFSET_KEY   = "library_bg_y_offset"      -- default: 0 (px)
local REFRESH_KEY  = "library_bg_force_refresh" -- default: false

local function patchCoverBrowser(plugin)
    local FileManager = require("apps/filemanager/filemanager")
    local ImageWidget = require("ui/widget/imagewidget")
    local MosaicMenu  = require("mosaicmenu")
    local PathChooser = require("ui/widget/pathchooser")
    local Screen      = require("device").screen
    local SpinWidget  = require("ui/widget/spinwidget")
    local UIManager   = require("ui/uimanager")

    -- -----------------------------------------------------------------------
    -- BG widget cache (module-level so paintTo can re-query it cheaply)
    -- -----------------------------------------------------------------------
    local bg_widget   = nil

    local function freeBg()
        if bg_widget and bg_widget.free then bg_widget:free() end
        bg_widget = nil
    end

    local function getBg()
        if bg_widget then return bg_widget end

        local path = G_reader_settings:readSetting(SETTINGS_KEY)
        if type(path) ~= "string" or path == "" then return nil end

        local f = io.open(path, "rb")
        if not f then
            logger.warn("Library BG: file not found:", path)
            return nil
        end
        f:close()

        local stretch = G_reader_settings:nilOrTrue(STRETCH_KEY)
        local invert  = G_reader_settings:isTrue(INVERT_KEY)

        bg_widget     = ImageWidget:new {
            file                  = path,
            width                 = Screen:getWidth(),
            height                = Screen:getHeight(),
            file_do_cache         = false,
            alpha                 = true,
            -- nil -> stretch to fill
            -- 0   -> scale to fit, keep aspect ratio (letterboxed)
            scale_factor          = stretch and nil or 0,
            -- true means: do NOT invert in night mode
            original_in_nightmode = not invert,
        }
        return bg_widget
    end

    local function reloadBg()
        freeBg()
        local fm = FileManager.instance
        if fm then
            fm:setupLayout()
            UIManager:setDirty(fm, "ui")
        end
    end


    local MosaicMenuItem = userpatch.getUpValue(
        MosaicMenu._updateItemsBuildUI, "MosaicMenuItem"
    )
    if MosaicMenuItem then
        local orig_build = MosaicMenu._updateItemsBuildUI
        MosaicMenu._updateItemsBuildUI = function(self)
            local _keep_upvalue = MosaicMenuItem
            return orig_build(self)
        end

        if not MosaicMenuItem.__library_bg_underline_cleared then
            MosaicMenuItem.__library_bg_underline_cleared = true
            local orig_paintTo = MosaicMenuItem.paintTo
            function MosaicMenuItem:paintTo(bb, x, y)
                if self._underline_container then
                    self._underline_container.linesize = 0
                    self._underline_container.padding  = 0
                end
                orig_paintTo(self, bb, x, y)
            end
        end
    end

    if not FileManager.__library_bg_patched then
        FileManager.__library_bg_patched = true
        local orig_setupLayout = FileManager.setupLayout

        function FileManager:setupLayout(...)
            orig_setupLayout(self, ...)
            if not (self[1] and self[1][1]) then return end

            local fm_ui = self[1][1]
            if fm_ui[1] then fm_ui[1].background = nil end

            if not fm_ui.__library_bg_hooked then
                fm_ui.__library_bg_hooked = true
                local orig_paintTo = fm_ui.paintTo
                function fm_ui:paintTo(bb, x, y)
                    local bg = getBg()
                    if bg then
                        local y_off = tonumber(
                            G_reader_settings:readSetting(OFFSET_KEY)
                        ) or 0
                        bg:paintTo(bb, x, y - y_off)
                    end
                    orig_paintTo(self, bb, x, y)
                end
            end

            if getBg() and G_reader_settings:isTrue(REFRESH_KEY) then
                UIManager:setDirty(self, "full")
            end
        end
    end

    -- -----------------------------------------------------------------------
    -- Plugin menu entry
    -- -----------------------------------------------------------------------
    if not plugin.__library_bg_menu_patched then
        plugin.__library_bg_menu_patched = true
        local orig_addToMainMenu = plugin.addToMainMenu

        function plugin:addToMainMenu(menu_items)
            if orig_addToMainMenu then
                orig_addToMainMenu(self, menu_items)
            end

            for _, item in ipairs(menu_items) do
                if item.text == "Library Background..." then return end
            end

            table.insert(menu_items, {
                text = "Library Background...",
                sub_item_table = {
                    {
                        text = "Choose image",
                        callback = function()
                            local current = G_reader_settings:readSetting(SETTINGS_KEY)
                                or "/mnt/onboard/"
                            local start_dir = current:match("(.*)/")
                                or "/mnt/onboard/"

                            UIManager:show(PathChooser:new {
                                path        = start_dir,
                                select_file = true,
                                show_files  = true,
                                onConfirm   = function(selected_path)
                                    G_reader_settings:saveSetting(
                                        SETTINGS_KEY, selected_path
                                    )
                                    reloadBg()
                                end,
                            })
                        end,
                    },
                    {
                        text = "Clear image",
                        callback = function()
                            G_reader_settings:delSetting(SETTINGS_KEY)
                            reloadBg()
                        end,
                        separator = true,
                    },
                    {
                        text = "Stretch to fit",
                        checked_func = function()
                            return G_reader_settings:nilOrTrue(STRETCH_KEY)
                        end,
                        callback = function()
                            local current =
                                G_reader_settings:nilOrTrue(STRETCH_KEY)
                            G_reader_settings:saveSetting(
                                STRETCH_KEY, not current
                            )
                            reloadBg()
                        end,
                    },
                    {
                        text = "Invert in night mode",
                        checked_func = function()
                            return G_reader_settings:isTrue(INVERT_KEY)
                        end,
                        callback = function()
                            local current =
                                G_reader_settings:isTrue(INVERT_KEY)
                            G_reader_settings:saveSetting(
                                INVERT_KEY, not current
                            )
                            if Screen.night_mode then reloadBg() end
                        end,
                        separator = true,
                    },
                    {
                        text_func = function()
                            local v = tonumber(
                                G_reader_settings:readSetting(OFFSET_KEY)
                            ) or 0
                            return string.format(
                                "Vertical offset: %d px", v
                            )
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local current = tonumber(
                                G_reader_settings:readSetting(OFFSET_KEY)
                            ) or 0
                            UIManager:show(SpinWidget:new {
                                value           = current,
                                value_min       = -500,
                                value_max       = 500,
                                value_step      = 5,
                                value_hold_step = 25,
                                title_text      =
                                "Vertical BG offset (px)",
                                info_text       =
                                    "Positive = shift up, negative = shift "
                                    .. "down. Use this to leave space for the "
                                    .. "SimpleUI navbar or a custom header.",
                                callback        = function(spin)
                                    G_reader_settings:saveSetting(
                                        OFFSET_KEY, spin.value
                                    )
                                    if touchmenu_instance then
                                        touchmenu_instance:updateItems()
                                    end
                                    -- No reloadBg needed: the wrap reads the
                                    -- setting on every paint. Just repaint.
                                    if FileManager.instance then
                                        UIManager:setDirty(
                                            FileManager.instance, "ui"
                                        )
                                    end
                                end,
                            })
                        end,
                    },
                    {
                        text = "Force full refresh on open",
                        checked_func = function()
                            return G_reader_settings:isTrue(REFRESH_KEY)
                        end,
                        callback = function()
                            local current =
                                G_reader_settings:isTrue(REFRESH_KEY)
                            G_reader_settings:saveSetting(
                                REFRESH_KEY, not current
                            )
                        end,
                    },
                },
            })
        end
    end


    if FileManager.instance then
        reloadBg()
    end

    logger.info("Library BG: applied (ImageWidget + setupLayout hook)")
end

userpatch.registerPatchPluginFunc("coverbrowser", patchCoverBrowser)
