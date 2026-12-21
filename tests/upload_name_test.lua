--[[
    Upload naming for photos and videos (issues 8 and 12).

    A render is uploaded under the catalog stem with the rendered file's
    extension: a JPEG rendered from an .ARW arrives as .jpg (issue 12), an .MOV
    exported as an H.264 .mp4 arrives as .mp4. A render of the same type, such
    as an "Original" export, keeps the catalog name. The round-trip matches on
    the stem, so it holds either way.

    Run from the repository root with any Lua 5.1+ interpreter:

        lua tests/upload_name_test.lua
]]

local failures, passes = 0, 0

local function check(name, condition, detail)
    if condition then
        passes = passes + 1
    else
        failures = failures + 1
        print("FAIL  " .. name .. (detail and ("  (" .. detail .. ")") or ""))
    end
end

dofile("picpeak-plugin.lrplugin/util.lua")

local function fakePhoto(fileName, isVideo)
    return {
        getFormattedMetadata = function(_, key)
            if key == "fileName" then return fileName end
        end,
        getRawMetadata = function(_, key)
            if key == "isVideo" then return isVideo end
        end,
    }
end

local photo = fakePhoto("IMG_1234.CR3", false)
check("a JPEG rendered from a RAW takes the rendered extension",
    util.uploadNameFor(photo, "/tmp/render/IMG_1234.jpg") == "IMG_1234.jpg",
    util.uploadNameFor(photo, "/tmp/render/IMG_1234.jpg"))
local arw = fakePhoto("_DSC9008.ARW", false)
check("an original RAW export keeps its catalog name",
    util.uploadNameFor(arw, "/tmp/render/_DSC9008.ARW") == "_DSC9008.ARW")
check("a DNG rendered from a RAW is named .dng",
    util.uploadNameFor(arw, "/tmp/render/_DSC9008.dng") == "_DSC9008.dng")
local jpg = fakePhoto("IMG_0001.JPG", false)
check("a JPEG rendered from a JPEG keeps the catalog name, case and all",
    util.uploadNameFor(jpg, "/tmp/render/IMG_0001.jpg") == "IMG_0001.JPG")
check("an extensionless render in a dotted folder keeps the catalog name",
    util.uploadNameFor(arw, "/tmp/render.1/_DSC9008") == "_DSC9008.ARW",
    util.uploadNameFor(arw, "/tmp/render.1/_DSC9008"))
check("a Windows path's folder dots are ignored too",
    util.extensionOf("C:\\Exports\\v1.2\\IMG_1") == nil)
check("a renamed render still takes the catalog stem",
    util.uploadNameFor(arw, "/tmp/render/Wedding-001.jpg") == "_DSC9008.jpg")

local mov = fakePhoto("CLIP_0001.MOV", true)
check("a transcoded video takes the rendered extension",
    util.uploadNameFor(mov, "/tmp/render/CLIP_0001.mp4") == "CLIP_0001.mp4",
    util.uploadNameFor(mov, "/tmp/render/CLIP_0001.mp4"))
check("an original video keeps its catalog name",
    util.uploadNameFor(mov, "/tmp/render/CLIP_0001.MOV") == "CLIP_0001.MOV")
check("a render without an extension leaves the catalog name",
    util.uploadNameFor(mov, "/tmp/render/CLIP_0001") == "CLIP_0001.MOV")

check("a refused photo keeps the server's reason",
    util.uploadFailureReason(photo, "HTTP 400 - Invalid image file") == "HTTP 400 - Invalid image file")
check("a refused video says what to enable",
    util.uploadFailureReason(mov, "HTTP 400 - Only image uploads are accepted on this endpoint")
        :find("video file type enabled", 1, true) ~= nil)
check("a failure without a reason still reads",
    util.uploadFailureReason(photo, nil) == "Upload failed")

check("a photo is never held to the video formats",
    util.unsupportedVideoReason(photo, "/tmp/render/IMG_1234.jpg") == nil)
check("an H.264 render is uploadable", util.unsupportedVideoReason(mov, "/tmp/render/CLIP_0001.mp4") == nil)
check("an original .MOV is uploadable", util.unsupportedVideoReason(mov, "/tmp/render/CLIP_0001.MOV") == nil)
local mts = fakePhoto("00012.MTS", true)
local reason = util.unsupportedVideoReason(mts, "/tmp/render/00012.MTS")
check("an original .MTS is refused before the upload, naming the fix",
    reason ~= nil and reason:find(".mts", 1, true) ~= nil and reason:find("H.264", 1, true) ~= nil, reason)
check("a video render without an extension is refused",
    util.unsupportedVideoReason(mov, "/tmp/render/CLIP_0001") ~= nil)

print(string.format("%d passed, %d failed", passes, failures))
if failures > 0 then os.exit(1) end
