--------------------------------------------------------------------------------
-- MyrrhAlert / Main.lua
-- Запуск, события, реакции окна, команда /myrrh.
--------------------------------------------------------------------------------
local Cfg, Stock, UI = MA.Cfg, MA.Stock, MA.UI
local started = false

-- Перерисовать надписи и окно по тому, что сейчас известно о запасах
local function Refresh()
	local state = {}
	for i, r in ipairs( MA.RESOURCES ) do
		state[ i ] = { key = r.key, low = Stock.IsLow( r.key ), amount = Stock.Amount( r.key ), threshold = MA.cfg[ r.key ] }
	end
	UI.Render( state )
end

local function RefreshCurrencies()
	Stock.ReadCurrencies()
	Refresh()
end

local bagCall = nil
local function RefreshBag()
	if bagCall then common.CancelDelayedCall( bagCall ) bagCall = nil end
	Stock.ReadBag()
	Refresh()
end

-- Изменилось количество какой-то валюты: нас интересуют только мирра и модули памяти
local function OnCurrencyValueChanged( p )
	if Stock.IsOurCurrency( p ) then RefreshCurrencies() end
end

-- В сумке появился, пропал или изменился предмет (например, уменьшилась стопка батарей)
local function OnBagItem( p )
	-- Ожидаем: событие про другой контейнер (банк, экипировка) — батареи считаем только в сумке
	if p.slotType ~= ITEM_CONT_INVENTORY then return end
	-- Ожидаем: предмет просто переложили внутри сумки — количество не изменилось, не пересчитываем
	if p.isNewItem == false or p.isRemovedItem == false then return end
	if not bagCall then
		bagCall = common.DelayedCall( 75, function()
			bagCall = nil
			RefreshBag()
		end )
	end
end

local function SetThreshold( key, n )
	Cfg.SetThreshold( key, n )
	Refresh()
end

-- /myrrh — открыть окно настроек; /myrrh <число> — сразу задать порог мирры (0 — выключить)
local function OnSlash( p )
	local text = string.lower( MA.Trim( MA.S( p.text ) ) )
	-- после /myrrh — конец строки или пробел: команду /myrrhabc своей не считаем
	local arg = ( text == "/myrrh" ) and "" or string.match( text, "^/myrrh%s+(.*)$" )
	-- Ожидаем: это чужая команда, а не /myrrh — не наше дело
	if not arg then return end
	if arg == "" then
		-- окно открывается со свежими количествами
		Stock.ReadCurrencies()
		RefreshBag()
		UI.ShowWindow( true )
		return
	end
	local n = Cfg.NormalizeThreshold( arg )
	-- Ожидаем: после /myrrh написано не число — подсказываем, как правильно, и порог не меняем
	if not n then
		MA.Chat( "порог — это число, например: /myrrh 100 (0 — выключить предупреждение). Окно настроек: /myrrh" )
		return
	end
	SetThreshold( "myrrh", n )
	MA.Chat( n > 0 and ( "порог " .. MA.Num( n ) .. ", мирры сейчас " .. MA.Num( Stock.Amount( "myrrh" ) ) ) or "предупреждение выключено (порог 0)" )
end

local function ToggleSettings()
	Stock.ReadCurrencies()
	RefreshBag()
	UI.ShowWindow( not MA.W( "MAWindow" ):IsVisible() )
end

local ignoreUntil = 0
local buttonPressed = false
local function ButtonMoved()
	local drag = DnD.Dragging and DnD.Widgets[ DnD.Dragging ]
	if not drag or drag.wtMovable ~= MA.W( "MAButton" ) then return false end
	local a, b = DnD.Place, DnD.Reset
	return a and b and ( a.posX ~= b.posX or a.posY ~= b.posY )
end

local function Now()
	return common.GetLocalDateTimeMs()
end

local REACTIONS = {
	ma_toggle = function( p )
		-- Одиночная реакция и пара нажатие/отпускание дают один щелчок.
		local pairedRelease = buttonPressed and p.active == false
		buttonPressed = p.active == true
		if pairedRelease or ButtonMoved() or Now() < ignoreUntil then return end
		ToggleSettings()
	end,
	ma_close = UI.OnClose,
	ma_apply = UI.OnApply,
	ma_threshold_enter = UI.OnEnter,
	ma_threshold_esc = UI.OnEsc,
	ma_threshold_focus = UI.OnFocus,
}

-- AOPanel: подписки ставятся до появления аватара, а кнопка - после готовности UI.
local panelReady, panelSeen, panelRegistered = false, false, false
local panelNames = { "UserAddon/AOPanelMod", "UserAddon/AOPanel", "UserAddon/AOPanelModFetish" }

local function PanelLoaded()
	for _, name in ipairs( panelNames ) do
		local info = common.GetAddonInfo( name )
		-- Ожидаем: панель не установлена или выключена - оставляем отдельную кнопку.
		if info and info.state == ADDON_STATE_LOADED then return true end
	end
	return false
end

-- Панель копирует дескриптор и пересоздаёт контейнер при изменении настроек.
-- При снятой галочке Show контейнер скрыт или с самого входа отсутствует.
local panelSlot
local function WatchSlot( slot )
	if panelSlot and panelSlot:IsValid() then
		if slot and panelSlot:GetInstanceId() == slot:GetInstanceId() then return end
		panelSlot:SetOnShowNotification( false )
	end
	panelSlot = slot
	if slot then slot:SetOnShowNotification( true ) end
end

local function SyncPanel()
	if not panelRegistered then return end
	for _, name in ipairs( panelNames ) do
		local form = common.GetAddonMainForm( name )
		-- Ожидаем: другая версия панели или форма ещё не создана — проверим снова на секундном событии.
		local main = form and form:GetChildUnchecked( "MainPanel", false )
		if main then
			local slot = main:GetChildUnchecked( "MyrrhAlert", false )
			WatchSlot( slot )
			MA.Show( MA.W( "MAButton" ), not slot or not slot:IsVisible() )
			return
		end
	end
	WatchSlot( nil )
	local info = common.GetAddonInfo( "UserAddon/AOPanelModFetish" )
	MA.Show( MA.W( "MAButton" ), info and info.state == ADDON_STATE_LOADED or false )
end
-- Пересоздание кнопки не всегда сопровождается событием видимости старого виджета.
local function CheckPanel()
	if panelRegistered and ( not panelSlot or not panelSlot:IsValid() ) then SyncPanel() end
end

common.RegisterEventHandler( function( p )
	if panelSlot and panelSlot:IsValid() and p.widget and p.widget:IsValid()
		and p.widget:GetInstanceId() == panelSlot:GetInstanceId() then SyncPanel() end
end, "EVENT_WIDGET_SHOW_CHANGED" )

local function PanelRegister()
	if not panelReady then return end
	common.SendUserModsEvent( "AOPANEL_SEND_ADDON", {
		name = "MyrrhAlert", sysName = "MyrrhAlert",
		param = { ptype = "button", size = 22, icon = MA.W( "AOPanelIcon" ),
			header = { val = userMods.ToWString( "" ) } }
	} )
	panelRegistered = true
	SyncPanel()
end

local function PanelStart()
	panelSeen = true
	PanelRegister() -- повторный START означает, что панель пересоздала свои кнопки
end

local function PanelState( p )
	if p.name == "UserAddon/MyrrhAlert" and ( p.state == ADDON_STATE_UNLOADING or p.state == ADDON_STATE_RELOADING ) then
		panelRegistered = false
		WatchSlot( nil )
		return
	end
	if p.name ~= panelNames[ 1 ] and p.name ~= panelNames[ 2 ] and p.name ~= panelNames[ 3 ] then return end
	if p.state == ADDON_STATE_LOADED then
		panelSeen = true
		if not panelRegistered then PanelRegister() end
	elseif p.state == ADDON_STATE_UNLOADING or p.state == ADDON_STATE_NOT_LOADED
		or p.state == ADDON_STATE_NOT_INITED or p.state == ADDON_STATE_RELOADING then
		panelSeen, panelRegistered = false, false
		WatchSlot( nil )
		if panelReady then MA.Show( MA.W( "MAButton" ), true ) end
	end
end

local function InitPanel()
	panelReady = true
	if panelSeen or PanelLoaded() then PanelRegister() end
end

common.RegisterEventHandler( PanelStart, "AOPANEL_START" )
common.RegisterEventHandler( PanelState, "EVENT_ADDON_LOAD_STATE_CHANGED" )
common.RegisterEventHandler( function( p )
	if panelReady and p.sender == "MyrrhAlert" then ToggleSettings() end
end, "AOPANEL_BUTTON_LEFT_CLICK" )


local function Start()
	if started then return end
	started = true
	Cfg.Load()
	UI.onThreshold = SetThreshold
	local button = MA.W( "MAButton" )
	DnD.Init( button, button, true, true )
	local stop = DnD.StopDragging
	DnD.StopDragging = function( success )
		if ButtonMoved() then ignoreUntil = Now() + 250 end
		return stop( success )
	end
	UI.Init()
	common.RegisterEventHandler( CheckPanel, "EVENT_SECOND_TIMER" )
	for name, fn in pairs( REACTIONS ) do common.RegisterReactionHandler( fn, name ) end
	common.RegisterEventHandler( OnCurrencyValueChanged, "EVENT_CURRENCY_VALUE_CHANGED" )
	common.RegisterEventHandler( OnCurrencyValueChanged, "EVENT_HIDDEN_CURRENCY_VALUE_CHANGED" )
	-- список валют меняется, когда у персонажа появляется первая мирра (или модуль памяти) или пропадает последняя
	common.RegisterEventHandler( RefreshCurrencies, "EVENT_CURRENCIES_CHANGED" )
	common.RegisterEventHandler( OnBagItem, "EVENT_CONTAINER_ITEM_ADDED" )
	common.RegisterEventHandler( OnBagItem, "EVENT_CONTAINER_ITEM_REMOVED" )
	common.RegisterEventHandler( OnBagItem, "EVENT_CONTAINER_ITEM_CHANGED" )
	common.RegisterEventHandler( OnSlash, "EVENT_UNKNOWN_SLASH_COMMAND" )
	Stock.ReadCurrencies()
	RefreshBag()
	InitPanel()
end

common.RegisterEventHandler( Start, "EVENT_AVATAR_CREATED" )
if avatar.IsExist() then Start() end
