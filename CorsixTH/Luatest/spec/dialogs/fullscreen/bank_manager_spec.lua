--[[ Copyright (c) 2026 Jan Bakalar

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE. --]]

-- The insurance companies' graphs in the bank manager: each company keeps what
-- it paid at the end of the last nine months, and the graph shows those and
-- the three payments it owes.
describe("Bank manager insurance graphs:", function()
  local Hospital, UIBankManager

  setup(function()
    require("corsixth")
    require("class_test_base")
    require("utility")
    require("map")
    require("hospital")
    Hospital = _G["Hospital"]
    require("window")
    require("dialogs/fullscreen")
    require("dialogs/fullscreen/bank_manager")
    UIBankManager = _G["UIBankManager"]
  end)

  local function hospital(paid)
    local received = {}
    local h = setmetatable({
      insurance = {"A", "B", "C"},
      insurance_balance = {{30, 20, 10}, {0, 0, 0}, {5, 0, 400}},
      insurance_paid = paid,
      receiveMoney = function(_, amount, why) received[#received + 1] = {amount, tostring(why)} end,
    }, {__index = Hospital})
    return h, received
  end

  local old_s
  before_each(function()
    old_s = rawget(_G, "_S")
    _G._S = {transactions = {insurance_colon = "Insurance:"}}
  end)
  after_each(function() _G._S = old_s end)

  it("pays what is owed for the month before last and keeps it", function()
    local h, received = hospital({{}, {}, {}})
    h:payInsuranceCompanies()
    assert.equal(2, #received)
    assert.equal(10, received[1][1])
    assert.equal(400, received[2][1])
    assert.same({0, 30, 20}, h.insurance_balance[1])
    assert.same({10}, h.insurance_paid[1])
    assert.same({0}, h.insurance_paid[2])
    assert.same({400}, h.insurance_paid[3])
  end)

  it("keeps nine months, the latest first", function()
    local h = hospital({{}, {}, {}})
    for month = 1, 12 do
      h.insurance_balance[1][3] = month * 100
      h:payInsuranceCompanies()
    end
    assert.same({1200, 1100, 1000, 900, 800, 700, 600, 500, 400}, h.insurance_paid[1])
  end)

  it("gives the graph nine months paid and three owed, the oldest first", function()
    local h = hospital({{90, 80, 70}, {}, {}})
    local points, now = h:insuranceGraph(1)
    assert.equal(10, now)
    for i = 1, 6 do assert.is_nil(points[i]) end
    assert.same({70, 80, 90}, {points[7], points[8], points[9]})
    -- Paid at the end of this month, the next and the one after
    assert.same({10, 20, 30}, {points[10], points[11], points[12]})
  end)

  it("shows the months owed only with the blue banknote option", function()
    local h = hospital({{90, 80, 70}, {}, {}})
    h.insurance_balance[1] = {3000, 20, 10}
    local function graph(blue)
      local window = setmetatable({
        chosen_insurance = 1,
        ui = {hospital = h, app = {config = {enable_insurance_blue_banknote = blue}}},
      }, {__index = UIBankManager})
      return window:graphPoints()
    end
    local points, step, now = graph(true)
    assert.equal(10, now)
    assert.same({10, 20, 3000}, {points[10], points[11], points[12]})
    assert.equal(500, step)
    points, step, now = graph(false)
    assert.equal(10, now)
    assert.same({70, 80, 90}, {points[7], points[8], points[9]})
    for i = 10, 12 do assert.is_nil(points[i]) end
    -- The rows fit the months paid only
    assert.equal(100, step)
  end)

  it("rounds a row of the graph to an amount easy to read", function()
    assert.equal(100, UIBankManager.graphStep(0))
    assert.equal(100, UIBankManager.graphStep(1000))
    assert.equal(200, UIBankManager.graphStep(1001))
    assert.equal(250, UIBankManager.graphStep(2400))
    assert.equal(500, UIBankManager.graphStep(4100))
    assert.equal(1000, UIBankManager.graphStep(6704))
    assert.equal(2500, UIBankManager.graphStep(20965))
  end)
end)
