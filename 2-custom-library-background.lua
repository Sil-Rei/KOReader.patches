local userpatch = require("userpatch")
local logger = require("logger")

local function patchCoverBrowser(plugin)
    local MosaicMenu = require("mosaicmenu")
    local Blitbuffer = require("ffi/blitbuffer")
    local RenderImage = require("ui/renderimage")
    local PathChooser = require("ui/widget/pathchooser")
    local UIManager = require("ui/uimanager")

    local SETTINGS_KEY = "library_bg_path"
    local bg_bb = nil

    local function loadBackground()
        if bg_bb and bg_bb.free then
            bg_bb:free()
        end
        bg_bb = nil

        local bg_path = G_reader_settings:readSetting(SETTINGS_KEY)
        if type(bg_path) ~= "string" or bg_path == "" then
            return
        end

        local f = io.open(bg_path, "rb")
        if not f then return end
        f:close()

        local raw_bb = RenderImage:renderImageFile(bg_path)
        if not raw_bb then return end

        local bb_type = raw_bb:getType()
        if bb_type == Blitbuffer.TYPE_BB8A or 
           bb_type == Blitbuffer.TYPE_BBRGB32 then
            bg_bb = Blitbuffer.new(
                raw_bb:getWidth(),
                raw_bb:getHeight(),
                Blitbuffer.TYPE_BBRGB32
            )
            bg_bb:fill(Blitbuffer.COLOR_WHITE)
            bg_bb:alphablitFrom(raw_bb)
            raw_bb:free()
        else
            bg_bb = raw_bb
        end
    end

    loadBackground()

    local MosaicMenuItem = userpatch.getUpValue(
        MosaicMenu._updateItemsBuildUI, 
        "MosaicMenuItem"
    )
    if MosaicMenuItem then
        local orig_build = MosaicMenu._updateItemsBuildUI
        MosaicMenu._updateItemsBuildUI = function(self)
            local _keep_upvalue = MosaicMenuItem
            return orig_build(self)
        end

        if not MosaicMenuItem.__library_bg_patched then
            MosaicMenuItem.__library_bg_patched = true
            local orig_paintTo = MosaicMenuItem.paintTo

            function MosaicMenuItem:paintTo(bb, x, y)
                if self._underline_container then
                    self._underline_container.linesize = 0
                    self._underline_container.padding = 0
                end

                if bg_bb and self.menu and self.entry and self.entry.idx then
                    local first_idx = (self.menu.page - 1) * self.menu.perpage + 1
                    if self.entry.idx == first_idx then
                        local start_y = y
                        if self.menu.item_margin then
                            start_y = y - self.menu.item_margin
                        end

                        local dest_w = math.min(bg_bb:getWidth(), bb:getWidth())
                        local dest_h = math.min(
                            bg_bb:getHeight() - start_y, 
                            bb:getHeight() - start_y
                        )
                        
                        if dest_w > 0 and dest_h > 0 then
                            bb:blitFrom(
                                bg_bb, 0, start_y, 0, start_y, dest_w, dest_h
                            )
                        end
                    end
                end
                orig_paintTo(self, bb, x, y)
            end
        end
    end

    if not plugin.__library_bg_menu_patched then
        plugin.__library_bg_menu_patched = true
        local orig_addToMainMenu = plugin.addToMainMenu

        function plugin:addToMainMenu(menu_items)
            if orig_addToMainMenu then
                orig_addToMainMenu(self, menu_items)
            end
            
            local is_already_added = false
            for _, item in ipairs(menu_items) do
                if item.text == "Library Background..." then
                    is_already_added = true
                    break
                end
            end
            
            if not is_already_added then
                table.insert(menu_items, {
                    text = "Library Background...",
                    sub_item_table = {
                        {
                            text = "Choose Image",
                            callback = function()
                                local current = G_reader_settings:readSetting(
                                    SETTINGS_KEY
                                ) or "/mnt/onboard/"
                                local start_dir = current:match("(.*)/") 
                                    or "/mnt/onboard/"
                                
                                UIManager:show(PathChooser:new{
                                    path = start_dir,
                                    select_file = true,
                                    show_files = true,
                                    onConfirm = function(selected_path)
                                        G_reader_settings:saveSetting(
                                            SETTINGS_KEY, selected_path
                                        )
                                        loadBackground()
                                        if plugin.cover_menu then
                                            plugin.cover_menu:updateItems()
                                        end
                                        UIManager:setDirty(nil, "ui")
                                    end,
                                })
                            end,
                        },
                        {
                            text = "Clear Image",
                            callback = function()
                                G_reader_settings:delSetting(SETTINGS_KEY)
                                loadBackground()
                                if plugin.cover_menu then
                                    plugin.cover_menu:updateItems()
                                end
                                UIManager:setDirty(nil, "ui")
                            end,
                        }
                    }
                })
            end
        end
    end
    
    logger.info("Library BG: full patch applied!")
end

userpatch.registerPatchPluginFunc("coverbrowser", patchCoverBrowser)
