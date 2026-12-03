' @copyright 2026 Joe Huss <detain@interserver.net>
' @license   MIT

' components/SkipButton.brs

' copyright 2026 Joe Huss


' ===========================================
' Skip Button Component
' Owns its button and exposes skipRequested interface
' ===========================================

sub Init()
    ' Find child nodes
    m.button = m.top.findNode("button")
    m.label = m.top.findNode("label")

    if m.button <> invalid then
        m.button.ObserveField("buttonSelected", "OnButtonSelected")
        m.button.visible = false
    end if

    ' Initialize marker state
    m.markers = {
        skip_intro_start: invalid
        skip_intro_end: invalid
        skip_outro_start: invalid
        skip_outro_end: invalid
    }

    m.currentPosition = 0
    m.isVisible = false
    m.activeMarkerType = ""
end sub

' Handle markers field change (set from external)
' [RT-003 review roku__exploiter M4] The field type only vouches for the
' CONTAINER the sender could stage; per-key values still ride untyped from the
' wire. One delegation to the guarded setMarkers — the parsing law lives in
' exactly one place in this file.
sub OnMarkersChange(event as Object)
    markerData = event.getData()
    setMarkers(markerData)
end sub

' [RT-003 review roku__exploiter M4] Admissibility probe for one skip-marker
' value: only real numerics (boxed or native — the ReadLong idiom from
' components/SyncPlayTask.brs accepts both shapes on-device) are trusted.
' Deliberately returns BOOLEAN, never the value: a round-trip of a numeric
' through an as-Object boundary re-boxes it, and the headless brs harness
' silently mis-compares boxed numerics (50 >= roInt(10) -> false) where the
' device would unbox. Callers test this verdict and then copy the raw wire
' member, so the stored value keeps the exact type the wire gave it.
function SkipMarkerIsNumeric(value as Object) as Boolean
    tp = type(value)
    if tp = "Integer" or tp = "roInt" or tp = "LongInteger" or tp = "roLongInteger" then return true
    if tp = "Float" or tp = "roFloat" or tp = "Double" or tp = "roDouble" then return true
    return false
end function

' Set marker data from playback info
' @param markerData Object - Object containing skip_intro_start, skip_intro_end, etc.
' [RT-003 review roku__exploiter M4] Parse-don't-validate at this boundary:
' per-key numeric verdict above; anything else — absent key, invalid, String,
' Boolean, container — is stored as invalid, which the range/target guards
' below already treat as "no marker". This is what keeps the mixed-type
' compares (position >= "10") and the typed-float skipRequested write
' unreachable from server-shaped data.
sub setMarkers(markerData as Object)
    if type(markerData) = "roAssociativeArray" then
        if SkipMarkerIsNumeric(markerData.skip_intro_start) then
            m.markers.skip_intro_start = markerData.skip_intro_start
        else
            m.markers.skip_intro_start = invalid
        end if
        if SkipMarkerIsNumeric(markerData.skip_intro_end) then
            m.markers.skip_intro_end = markerData.skip_intro_end
        else
            m.markers.skip_intro_end = invalid
        end if
        if SkipMarkerIsNumeric(markerData.skip_outro_start) then
            m.markers.skip_outro_start = markerData.skip_outro_start
        else
            m.markers.skip_outro_start = invalid
        end if
        if SkipMarkerIsNumeric(markerData.skip_outro_end) then
            m.markers.skip_outro_end = markerData.skip_outro_end
        else
            m.markers.skip_outro_end = invalid
        end if
    else
        if markerData <> invalid then print "[RT-003] ignoring non-associative-array skip marker payload"
        m.markers.skip_intro_start = invalid
        m.markers.skip_intro_end = invalid
        m.markers.skip_outro_start = invalid
        m.markers.skip_outro_end = invalid
    end if

    ' Reset visibility when markers change
    m.isVisible = false
    m.activeMarkerType = ""
    if m.button <> invalid then
        m.button.visible = false
    end if
end sub

' Update button visibility based on current position
' @param position Float - Current playback position in seconds
' @return Boolean - True if position is in a marker range
function updatePosition(position as Float) as Boolean
    m.currentPosition = position

    ' Check if position is within intro marker range
    if isPositionInIntroRange(position) then
        showButton("intro")
        return true
    end if

    ' Check if position is within outro marker range
    if isPositionInOutroRange(position) then
        showButton("outro")
        return true
    end if

    ' Not in any marker range
    if m.isVisible then
        hideButton()
    end if
    return false
end function

' Check if position is within intro marker range
' @param position Float - Current position in seconds
' @return Boolean
function isPositionInIntroRange(position as Float) as Boolean
    if m.markers.skip_intro_start = invalid or m.markers.skip_intro_end = invalid then
        return false
    end if

    return position >= m.markers.skip_intro_start and position <= m.markers.skip_intro_end
end function

' Check if position is within outro marker range
' @param position Float - Current position in seconds
' @return Boolean
function isPositionInOutroRange(position as Float) as Boolean
    if m.markers.skip_outro_start = invalid or m.markers.skip_outro_end = invalid then
        return false
    end if

    return position >= m.markers.skip_outro_start and position <= m.markers.skip_outro_end
end function

' Show the skip button with appropriate label
' @param markerType String - "intro" or "outro"
sub showButton(markerType as String)
    if m.button = invalid then return

    m.activeMarkerType = markerType
    m.isVisible = true
    m.button.visible = true

    if m.label <> invalid then
        if markerType = "intro" then
            m.label.text = Translate("player_skip_intro")
        else if markerType = "outro" then
            m.label.text = Translate("player_skip_outro")
        end if
    end if
end sub

' Hide the skip button
sub hideButton()
    if m.button = invalid then return

    m.isVisible = false
    m.activeMarkerType = ""
    m.button.visible = false
end sub

' Handle button press - seek to end of marker
sub OnButtonSelected()
    targetPosition = 0#

    if m.activeMarkerType = "intro" then
        targetPosition = m.markers.skip_intro_end
    else if m.activeMarkerType = "outro" then
        targetPosition = m.markers.skip_outro_end
    end if

    ' Fire skipRequested interface field - this is what PlayerScene observes
    m.top.skipRequested = targetPosition
end sub

' Get the target seek position without triggering seek
' Useful for external callers to get the position first
' @return Float - Target position in seconds
' [S-roku-14] the stored marker seconds are returned through CSng and the
' neutral arm is the 0! single-precision literal: the declared Float contract
' above is now EXECUTED, not just declared. The values arrive from the wire
' as Integers (PlayerScene parses roInteger markers) and the old shape handed
' those Integers straight back - firmware widens silently, but the headless
' brs harness enforces the declared return type with no widening, and the
' battery driving this function live (tests/unit/SkipButton.test.brs, re-
' aimed by the same step) convicted the mismatch. CSng is stock BrightScript;
' every value is unchanged.
function getTargetPosition() as Float
    if m.activeMarkerType = "intro" then
        return CSng(m.markers.skip_intro_end)
    else if m.activeMarkerType = "outro" then
        return CSng(m.markers.skip_outro_end)
    end if
    return 0!
end function

' Check if intro markers are available
' @return Boolean
function hasIntroMarkers() as Boolean
    return m.markers.skip_intro_start <> invalid and m.markers.skip_intro_end <> invalid
end function

' Check if outro markers are available
' @return Boolean
function hasOutroMarkers() as Boolean
    return m.markers.skip_outro_start <> invalid and m.markers.skip_outro_end <> invalid
end function

' Clean up observers
sub cleanup()
    if m.button <> invalid then
        m.button.UnObserveField("buttonSelected")
    end if
end sub