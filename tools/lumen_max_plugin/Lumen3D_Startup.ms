-- Auto-registers "Lumen 3D" menu in Autodesk 3ds Max 2021-2026 on startup.
-- Uses the modern Qt MenuManager callback on 3ds Max 2025+ and falls back to legacy menuMan on 2021-2024.
(
    fn lumen_register_menu_modern = (
        local menuMgr = callbacks.notificationParam()
        if menuMgr == undefined do return false
        local mainMenuBar = menuMgr.mainMenuBar
        if mainMenuBar == undefined do return false
        local existing = mainMenuBar.findMenu "Lumen 3D"
        if existing != undefined do return true
        local newMenu = mainMenuBar.createSubMenu "f8f53d0e-3b7e-4d1c-9a62-6a1d0c9a2025" "Lumen 3D"
        if newMenu != undefined do (
            -- MacroScript action table id = 647394, persistent id = "<actionName>`<category>"
            newMenu.createAction "Lumen3D_ExportAction" 647394 "LumenExportGlb`Lumen 3D"
        )
        return true
    )

    fn lumen_register_menu_legacy = (
        try (
            local mainMenuBar = menuMan.getMainMenuBar()
            if mainMenuBar != undefined do (
                local existing = menuMan.findMenu "Lumen 3D"
                if existing != undefined do menuMan.unRegisterMenu existing
                local lumenMenu = menuMan.createMenu "Lumen 3D"
                local exportItem = menuMan.createActionItem "LumenExportGlb" "Lumen 3D"
                if exportItem != undefined do (
                    exportItem.setTitle "Eksport (GLB / .lumenpkg)..."
                    exportItem.setUseCustomTitle true
                    lumenMenu.addItem exportItem -1
                )
                local subMenuItem = menuMan.createSubMenuItem "Lumen 3D" lumenMenu
                mainMenuBar.addItem subMenuItem -1
                menuMan.updateMenuBar()
            )
        ) catch (
            format "[Lumen 3D] Legacy menu skipped: %\n" (getCurrentException())
        )
    )

    local maxVer = (maxVersion())[1]
    if maxVer >= 27000 then (
        try (
            callbacks.removeScripts id:#Lumen3DMenu
            global lumen_cb_register_menu = lumen_register_menu_modern
            callbacks.addScript #cuiRegisterMenus "lumen_cb_register_menu()" id:#Lumen3DMenu
        ) catch (
            format "[Lumen 3D] Modern menu callback skipped: %\n" (getCurrentException())
        )
    ) else (
        lumen_register_menu_legacy()
    )
)
