-- Run only by tests/run.ps1 and tests/run.sh to prove that a failing test makes mpv exit
-- with code 1. Never put real tests here.
return function(t)
    t.test("passes", function()
        t.eq(1, 1)
    end)

    t.test("fails on purpose", function()
        t.eq(1, 2)
    end)
end
