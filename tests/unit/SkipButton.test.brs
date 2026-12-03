' tests/unit/SkipButton.test.brs
' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT
'
' [S-roku-14] re-aim: the headless factory (source/player/SkipButton.brs)
' has been retired - its copy of the intro/outro laws drifted from the live
' component and the orphan was dead weight (zero production call sites). This
' suite now drives the ONE live implementation, components/SkipButton.brs,
' through the runner's EXTRA_SOURCES door (tests/scripts/run-headless-unit.mjs
' loads that file verbatim, so the component's top-levels are callable and m
' binds to the global associative array - the same door the RemoteKeys alias
' suite rides). The 22 landing leg names are preserved on purpose for history and for
' the runner's per-suite accounting.
'
' Harness contract:
'   - skipHarnessSeed() clears prior state, installs a mock m.top whose
'     findNode returns a live-behaving button AA for "button" and INVALID for
'     "label". With the label absent, showButton commits the MODEL only and
'     never reaches the Translate catalog call - the same guard the component
'     carries on-device - which keeps these legs headless-safe (the brs
'     harness cannot load locale catalogs: the LoadLocaleStrings crash family
'     named in the runner's EXCLUDED_TESTS registry).
'   - Every leg ends with the "<Name> passed" trailer; this suite is opted
'     into TRAILER_REQUIRED_SUITES, so a silently truncated leg reddens the
'     battery instead of vacuously passing.
'   - setMarkers state lives on the global AA (m.markers), mirroring
'     component scope exactly.
'
' Device plan: RETIRED here (S-roku-14). The batch-2 adapter class, its spec
' imports, and the bsconfig.rooibos.json remap pair were removed with this
' re-aim because the subject is now a component-scope door file; per the
' tests/rooibos-NOTES.md door law a spec-scope import of a component-owned
' .brs double-declares against its XML attachment, so the headless battery is
' the sole executor of these 26 legs (22 landing legs + the four [S-roku-14 r1]
'
' boundary legs; the names stay in tests/rooibos-NOTES.md
' history).

' ---- harness ----

function skipMockNode() as Object
    return {
        visible: true
        text: ""
        width: 0
        height: 0
        translation: [0, 0]
        ObserveField: sub(fieldName as String, handlerName as String)
        end sub
        UnObserveField: sub(fieldName as String)
        end sub
    }
end function

function skipHarnessSeed() as Object
    g = GetGlobalAA()
    ' wipe every member the component (or a prior leg) may have parked on m
    for each key in ["top", "button", "label", "markers", "currentPosition", "isVisible", "activeMarkerType", "skipMockButton", "skipMockTop"]
        g.delete(key)
    end for
    button = skipMockNode()
    top = {
        findNode: function(nodeId as String) as Object
            if nodeId = "button" then return GetGlobalAA().skipMockButton
            return invalid
        end function
        skipRequested: 0
    }
    g.skipMockButton = button
    g.skipMockTop = top
    g.top = top
    g.button = button
    ' m.label is deliberately NEVER set (invalid) - see harness contract.
    Init()
    return g
end function

' ---- Init ----

sub TestSkipButtonInit()
    g = skipHarnessSeed()
    assertEqual(g.isVisible, false)
    assertEqual(g.activeMarkerType, "")
    assertEqual(g.button.visible, false)
    assertEqual(g.markers.skip_intro_start, invalid)
    assertEqual(g.markers.skip_outro_end, invalid)
    print "TestSkipButtonInit passed"
end sub

' ---- setMarkers ----

sub TestSetMarkersWithIntro()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertEqual(g.markers.skip_intro_start, 10)
    assertEqual(g.markers.skip_intro_end, 90)
    assertTrue(hasIntroMarkers())
    assertFalse(hasOutroMarkers())
    print "TestSetMarkersWithIntro passed"
end sub

sub TestSetMarkersWithOutro()
    g = skipHarnessSeed()
    setMarkers({ skip_outro_start: 2340, skip_outro_end: 2520 })
    assertEqual(g.markers.skip_outro_start, 2340)
    assertEqual(g.markers.skip_outro_end, 2520)
    assertTrue(hasOutroMarkers())
    assertFalse(hasIntroMarkers())
    print "TestSetMarkersWithOutro passed"
end sub

sub TestSetMarkersWithBoth()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90, skip_outro_start: 2340, skip_outro_end: 2520 })
    assertEqual(g.markers.skip_intro_start, 10)
    assertEqual(g.markers.skip_intro_end, 90)
    assertEqual(g.markers.skip_outro_start, 2340)
    assertEqual(g.markers.skip_outro_end, 2520)
    assertTrue(hasIntroMarkers())
    assertTrue(hasOutroMarkers())
    print "TestSetMarkersWithBoth passed"
end sub

sub TestSetMarkersNullClears()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertTrue(hasIntroMarkers())
    setMarkers(invalid)
    assertEqual(g.markers.skip_intro_start, invalid)
    assertEqual(g.markers.skip_intro_end, invalid)
    assertFalse(hasIntroMarkers())
    assertEqual(g.isVisible, false)
    print "TestSetMarkersNullClears passed"
end sub

' ---- range predicates ----

sub TestIsPositionInIntroRangeTrue()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertTrue(isPositionInIntroRange(50))
    print "TestIsPositionInIntroRangeTrue passed"
end sub

' [S-roku-14 r1] inclusive-boundary restoration: the r0 rewrite dropped the
' ==start / ==end probes the old factory suite carried INSIDE its True legs.
' Flipping the >= at components/SkipButton.brs:141 reddens the start-edge leg;
' flipping the <= reddens the end-edge leg - mutation-proven at r1.
sub TestIsPositionInIntroRangeStartEdge()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertTrue(isPositionInIntroRange(10))
    print "TestIsPositionInIntroRangeStartEdge passed"
end sub

sub TestIsPositionInIntroRangeEndEdge()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertTrue(isPositionInIntroRange(90))
    print "TestIsPositionInIntroRangeEndEdge passed"
end sub

sub TestIsPositionInIntroRangeFalse()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertFalse(isPositionInIntroRange(100))
    print "TestIsPositionInIntroRangeFalse passed"
end sub

sub TestIsPositionInIntroRangeNoMarkers()
    g = skipHarnessSeed()
    assertFalse(isPositionInIntroRange(50))
    print "TestIsPositionInIntroRangeNoMarkers passed"
end sub

sub TestIsPositionInOutroRangeTrue()
    g = skipHarnessSeed()
    setMarkers({ skip_outro_start: 2340, skip_outro_end: 2520 })
    assertTrue(isPositionInOutroRange(2400))
    print "TestIsPositionInOutroRangeTrue passed"
end sub

sub TestIsPositionInOutroRangeStartEdge()
    g = skipHarnessSeed()
    setMarkers({ skip_outro_start: 2340, skip_outro_end: 2520 })
    assertTrue(isPositionInOutroRange(2340))
    print "TestIsPositionInOutroRangeStartEdge passed"
end sub

sub TestIsPositionInOutroRangeEndEdge()
    g = skipHarnessSeed()
    setMarkers({ skip_outro_start: 2340, skip_outro_end: 2520 })
    assertTrue(isPositionInOutroRange(2520))
    print "TestIsPositionInOutroRangeEndEdge passed"
end sub

sub TestIsPositionInOutroRangeFalse()
    g = skipHarnessSeed()
    setMarkers({ skip_outro_start: 2340, skip_outro_end: 2520 })
    assertFalse(isPositionInOutroRange(2000))
    print "TestIsPositionInOutroRangeFalse passed"
end sub

' ---- updatePosition show/hide dispatch ----

sub TestUpdatePositionShowsIntroButton()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertTrue(updatePosition(50))
    assertEqual(g.isVisible, true)
    assertEqual(g.activeMarkerType, "intro")
    assertEqual(g.button.visible, true)
    print "TestUpdatePositionShowsIntroButton passed"
end sub

sub TestUpdatePositionShowsOutroButton()
    g = skipHarnessSeed()
    setMarkers({ skip_outro_start: 2340, skip_outro_end: 2520 })
    assertTrue(updatePosition(2400))
    assertEqual(g.isVisible, true)
    assertEqual(g.activeMarkerType, "outro")
    print "TestUpdatePositionShowsOutroButton passed"
end sub

sub TestUpdatePositionReturnsFalseWhenNotInRange()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    assertFalse(updatePosition(500))
    assertEqual(g.isVisible, false)
    print "TestUpdatePositionReturnsFalseWhenNotInRange passed"
end sub

' ---- getTargetPosition ----

sub TestGetTargetPositionIntro()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    updatePosition(50)
    assertEqual(getTargetPosition(), 90)
    print "TestGetTargetPositionIntro passed"
end sub

sub TestGetTargetPositionOutro()
    g = skipHarnessSeed()
    setMarkers({ skip_outro_start: 2340, skip_outro_end: 2520 })
    updatePosition(2400)
    assertEqual(getTargetPosition(), 2520)
    print "TestGetTargetPositionOutro passed"
end sub

sub TestGetTargetPositionNoActiveMarker()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    updatePosition(500)
    assertEqual(getTargetPosition(), 0)
    print "TestGetTargetPositionNoActiveMarker passed"
end sub

' ---- range isolation (intro must not trigger outro and vice versa) ----

sub TestIntroDoesNotTriggerOutro()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90, skip_outro_start: 2340, skip_outro_end: 2520 })
    assertTrue(updatePosition(50))
    assertEqual(g.activeMarkerType, "intro")
    assertFalse(isPositionInOutroRange(50))
    print "TestIntroDoesNotTriggerOutro passed"
end sub

sub TestOutroDoesNotTriggerIntro()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90, skip_outro_start: 2340, skip_outro_end: 2520 })
    assertTrue(updatePosition(2400))
    assertEqual(g.activeMarkerType, "outro")
    assertFalse(isPositionInIntroRange(2400))
    print "TestOutroDoesNotTriggerIntro passed"
end sub

' ---- [RT-003] wire shape: the live parse boundary (CHECK95 R5 custody) ----
' Marker data arrives over the wire, and a STRING "10" used to sail through
' comparisons and poison state: getTargetPosition() returned the string "90"
' and PlayerScene's seek silently failed. The live component now probes every
' skip_* value through SkipMarkerIsNumeric (a BOOLEAN verdict - the component
' keeps the m.isNumericMarker float-arms bug out: roFloat/roDouble type names
' are matched, and the probe is called directly, not via a broken m. dict
' lookup on an object whose methods are top-levels) - non-numeric entries
' become invalid, the guards reject them, and the button never shows. The
' headless factory twin these legs used to drive is retired [S-roku-14]; the
' same four legs now convict the live boundary itself.

sub TestSetMarkersStringValuesBecomeInvalid()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: "10", skip_intro_end: "90" })
    assertEqual(g.markers.skip_intro_start, invalid)
    assertEqual(g.markers.skip_intro_end, invalid)
    assertFalse(hasIntroMarkers())
    assertFalse(updatePosition(5))
    assertEqual(getTargetPosition(), 0)
    print "TestSetMarkersStringValuesBecomeInvalid passed"
end sub

sub TestSetMarkersNonAssocArrayClears()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10, skip_intro_end: 90 })
    ' a fresh payload that is not an roAssociativeArray must clear the slate
    ' rather than merge into the previous markers
    notAssoc = [10, 90]
    setMarkers(notAssoc)
    assertEqual(g.markers.skip_intro_start, invalid)
    assertEqual(g.markers.skip_intro_end, invalid)
    assertFalse(hasIntroMarkers())
    print "TestSetMarkersNonAssocArrayClears passed"
end sub

sub TestSetMarkersFloatSecondsKept()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10.0, skip_intro_end: 90.5 })
    assertEqual(g.markers.skip_intro_start, 10.0)
    assertEqual(g.markers.skip_intro_end, 90.5)
    assertTrue(hasIntroMarkers())
    assertEqual(getTargetPosition(), 0)
    print "TestSetMarkersFloatSecondsKept passed"
end sub

sub TestSetMarkersHalfPairIsNotAPair()
    g = skipHarnessSeed()
    setMarkers({ skip_intro_start: 10 })
    assertEqual(g.markers.skip_intro_start, 10)
    assertEqual(g.markers.skip_intro_end, invalid)
    assertFalse(hasIntroMarkers())
    assertFalse(isPositionInIntroRange(5))
    assertFalse(updatePosition(5))
    print "TestSetMarkersHalfPairIsNotAPair passed"
end sub
