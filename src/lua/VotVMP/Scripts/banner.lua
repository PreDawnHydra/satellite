-- A line of text in the middle of the upper screen, for things a player must not miss. Banner.show(nil) hides it.
local U = require("util")
local G = require("game")
local M = {}
local widget, block, shown

local function part(tree, class, name) return StaticConstructObject(StaticFindObject("/Script/UMG." .. class), tree, FName(name)) end
local function build()
  local pc = G.controller(); if not pc then return false end
  local w = G.widget_lib():Create(pc, StaticFindObject("/Script/UMG.UserWidget"), pc)
  if not U.valid(w) or not U.valid(w.WidgetTree) then return false end
  local canvas = part(w.WidgetTree, "CanvasPanel", "votvmp_banner_canvas")
  w.WidgetTree.RootWidget = canvas
  block = part(w.WidgetTree, "TextBlock", "votvmp_banner_text")
  local slot = canvas:AddChildToCanvas(block)
  slot:SetAnchors({ Minimum = { X = 0.5, Y = 0 }, Maximum = { X = 0.5, Y = 0 } })
  slot:SetAlignment({ X = 0.5, Y = 0 }); slot:SetPosition({ X = 0, Y = 90 }); slot:SetAutoSize(true)
  U.try("banner font", function()
    local f = block.Font; f.Size = 20; block:SetFont(f)
    block:SetJustification(1); block:SetShadowOffset({ X = 1, Y = 1 }); block:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.9 })
  end)
  canvas:SetVisibility(3)          -- 3 = seen, but never in the way of the mouse
  w:AddToViewport(890)
  widget = w
  return true
end

function M.show(text)
  if not text then
    if U.valid(widget) then widget:RemoveFromViewport() end
    widget, block, shown = nil, nil, nil
    return
  end
  if not (U.valid(widget) and widget:IsInViewport()) then shown = nil; if not U.try("banner", build) then return end end
  if text ~= shown then shown = text; block:SetText(FText(text)) end
end
function M.text() return shown end
return M
