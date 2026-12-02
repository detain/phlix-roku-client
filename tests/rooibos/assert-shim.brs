' ===========================================================================
' Phlix device-side assert shim (S-roku-03 keystone, part 1/4).
'
' Byte-compatible mirror of the headless harness PRELUDE in
' tests/scripts/run-headless-unit.mjs so the SAME flat tests/unit/*.test.brs
' subs run unmodified on a Roku device under Rooibos: test bodies only ever
' call assertTrue/assertFalse/assertEqual/assertNotEqual, and failures
' accumulate in GetGlobalAA().hdr_fails exactly like the headless __Dispatch
' protocol. The Rooibos adapter class in unit-batch.spec.bs resets the
' counter in beforeEach and converts a non-zero afterEach value into a real
' this.fail(...) attributed to the current test.
'
' Deliberate deviations from the headless PRELUDE (each noted inline):
'   - __brsHdrFail self-initialises hdr_fails. Headless relies on __Dispatch
'     seeding it first; on device a stray call before the first reset must
'     never crash on invalid + 1.
'   - No Right() shadow. The headless repo redefines Right() to work around
'     a brs (interpreter) off-by-one defect; real Roku BrightScript implements
'     Right() correctly, so shadowing it here would only paper over a defect
'     that does not exist on the target platform.
' ===========================================================================

sub __brsHdrFail(msg)
    g = GetGlobalAA()
    ' deviation (see header): guard the first increment
    if not g.doesExist("hdr_fails") then g.addReplace("hdr_fails", 0)
    g.hdr_fails = g.hdr_fails + 1
    print "HDR-FAIL " + msg
end sub

sub __brsHdrReset()
    g = GetGlobalAA()
    g.addReplace("hdr_fails", 0)
end sub

function __brsHdrCount() as Integer
    g = GetGlobalAA()
    if g.doesExist("hdr_fails") then return g.hdr_fails
    return 0
end function

sub assertTrue(cond, msg = "")
    if not cond then __brsHdrFail("assertTrue: " + msg)
end sub

sub assertFalse(cond, msg = "")
    if cond then __brsHdrFail("assertFalse: " + msg)
end sub

function ToCompareText(v as dynamic) as String
    if v = invalid then return "invalid"
    t = type(v)
    if t = "roArray" or t = "roAssociativeArray" or t = "array" then
        return __phlixCompareDump(v, t)
    end if
    if t = "Boolean" then
        if v then return "true"
        return "false"
    end if
    return v + ""
end function

' [DEV] PRELUDE renders containers with EncodeJSON; brighterscript 0.73.8
' declares neither EncodeJSON nor bslib-ToStr as resolvable callables for a
' bare .brs file (BS1140 under the rooibos build gate), so the device mirror
' hand-rolls a leaf dump with BrightScript-native primitives only. This is
' message-text ONLY: assertEqual compares raw values with <>, exactly as the
' headless PRELUDE does, so zero assertion semantics change.
function __phlixCompareDump(v as dynamic, t as String) as String
    out = ""
    if t = "roAssociativeArray" then
        first = true
        for each k in v.keys()
            if not first then out = out + ", "
            first = false
            item = v[k]
            it = type(item)
            if it = "roArray" or it = "roAssociativeArray" then
                out = out + "\"" + k + "\":" + it
            else
                out = out + "\"" + k + "\":" + __phlixLeaf(item)
            end if
        end for
        return "{" + out + "}"
    end if
    firstA = true
    for each item in v
        if not firstA then out = out + ", "
        firstA = false
        it2 = type(item)
        if it2 = "roArray" or it2 = "roAssociativeArray" then
            out = out + it2
        else
            out = out + __phlixLeaf(item)
        end if
    end for
    return "[" + out + "]"
end function

function __phlixLeaf(x as dynamic) as String
    if x = invalid then return "invalid"
    t = type(x)
    if t = "Boolean" then
        if x then return "true"
        return "false"
    end if
    if t = "roString" then return "\"" + x + "\""
    if t = "roInt" or t = "roInteger" or t = "Integer" then return x + ""
    if t = "roFloat" or t = "roDouble" or t = "LongInt" then return x + ""
    return t
end function

sub assertEqual(actual, expected, msg = "", note = "")
    if actual <> expected then
        print "HDR-DETAIL actual=[" + ToCompareText(actual) + "] expected=[" + ToCompareText(expected) + "] " + note
        __brsHdrFail("assertEqual: " + msg)
    end if
end sub

sub assertNotEqual(actual, expected, msg = "")
    if actual = expected then __brsHdrFail("assertNotEqual: " + msg)
end sub
