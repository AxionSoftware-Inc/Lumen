-- Fast binary mesh dumper for Lumen 3ds Max Exporter.
-- Dumps world/local TriMesh buffers (positions, normals, faces, matIDs, smoothGroups, UV channel 1)
-- directly from MaxScript to disk at native C++ speed (10-20x faster than per-vertex pymxs loops).
--
-- Format ("LMX1"):
--   Header: uint32 magic ('LMX1'), uint32 version (1), uint32 objCount, float32 unitScaleToMeters
--   Per object:
--     uint32 nodeAnimHandle
--     uint32 baseAnimHandle (0 if unique modifiers / uninstanced)
--     int32  isInstancedRef (1 if geometry omitted and reuses an earlier baseAnimHandle)
--     int32  hasMirror (1 if negative objectTransform determinant -> bake world & flip winding)
--     float32[16] gltfColMajorMatrix (computed from node.objectTransform, meters, Y-up)
--     uint32 nameLen + UTF8 bytes (actually ASCII/safe UTF8 chars)
--     uint32 layerLen + UTF8 bytes
--     If isInstancedRef == 0:
--       uint32 vertCount
--       float32[vertCount * 3] localPos (glTF Y-up meters, relative to objectTransform if !hasMirror else world)
--       uint32 faceCount
--       uint32[faceCount * 3] faceVerts (0-based)
--       uint32[faceCount]     faceMatIDs (1-based Max matID)
--       uint32[faceCount]     faceSmoothGroups
--       uint32 uvVertCount (0 if no map channel 1)
--       float32[uvVertCount * 2] uvCoords (u, 1-v flipped for glTF)
--       uint32[faceCount * 3] tvFaces (0-based, present only if uvVertCount > 0)

fn lumen_dump_string fs s = (
    local safe = if s == undefined then "" else (s as string)
    local n = safe.count
    writeLong fs n #unsigned
    for i = 1 to n do (
        local code = bit.charAsInt safe[i]
        if code > 127 then code = 95 -- replace non-ASCII with '_' safely in binary header
        writeByte fs code #unsigned
    )
)

fn lumen_write_gltf_matrix fs tm unitScale = (
    -- Max Z-up row-major (row1, row2, row3, row4) -> glTF Y-up col-major:
    --   col0 = R * bx, col1 = R * bz, col2 = R * (-by), col3 = S * R * org
    local bx = tm.row1
    local by = tm.row2
    local bz = tm.row3
    local org = tm.row4
    -- col0
    writeFloat fs bx.x; writeFloat fs bx.z; writeFloat fs (-bx.y); writeFloat fs 0.0
    -- col1
    writeFloat fs bz.x; writeFloat fs bz.z; writeFloat fs (-bz.y); writeFloat fs 0.0
    -- col2
    writeFloat fs (-by.x); writeFloat fs (-by.z); writeFloat fs by.y; writeFloat fs 0.0
    -- col3
    writeFloat fs (org.x * unitScale); writeFloat fs (org.z * unitScale); writeFloat fs (-org.y * unitScale); writeFloat fs 1.0
)

fn lumen_mat_det3 tm = (
    local a = tm.row1; local b = tm.row2; local c = tm.row3
    return (a.x * (b.y * c.z - b.z * c.y) - a.y * (b.x * c.z - b.z * c.x) + a.z * (b.x * c.y - b.y * c.x))
)

fn lumen_dump_nodes outPath nodeHandles unitScale = (
    local fs = fopen outPath "wb"
    if fs == undefined do return false

    local validCount = nodeHandles.count
    -- Magic 'LMX1' = 0x31584D4C
    writeLong fs 0x31584D4C #unsigned
    writeLong fs 1 #unsigned
    writeLong fs validCount #unsigned
    writeFloat fs unitScale

    local seenBases = #()
    local seenBaseFlags = #()

    for idx = 1 to validCount do (
        local nh = nodeHandles[idx]
        local obj = getAnimByHandle nh
        if obj == undefined or not (isValidNode obj) do (
            writeLong fs nh #unsigned
            writeLong fs 0 #unsigned
            writeLong fs -1 #signed -- skip marker
            continue
        )

        local tm = obj.objectTransform
        local det = lumen_mat_det3 tm
        local isMirror = (det < 0.0)
        local hasMods = (obj.modifiers.count > 0)
        local baseObj = obj.baseObject
        local baseHandle = if (not hasMods and not isMirror and baseObj != undefined) then (getHandleByAnim baseObj) else 0

        local isInstRef = 0
        if baseHandle != 0 do (
            local foundIdx = findItem seenBases baseHandle
            if foundIdx > 0 then (
                isInstRef = 1
            ) else (
                append seenBases baseHandle
            )
        )

        writeLong fs nh #unsigned
        writeLong fs baseHandle #unsigned
        writeLong fs isInstRef #signed
        writeLong fs (if isMirror then 1 else 0) #signed
        lumen_write_gltf_matrix fs tm unitScale
        lumen_dump_string fs obj.name
        local lName = if obj.layer != undefined then obj.layer.name else "0"
        lumen_dump_string fs lName

        if isInstRef == 0 do (
            local m = undefined
            try (m = snapshotAsMesh obj) catch (m = undefined)
            if m == undefined or m.numverts == 0 or m.numfaces == 0 then (
                writeLong fs 0 #unsigned
                writeLong fs 0 #unsigned
                writeLong fs 0 #unsigned
                if m != undefined do delete m
            ) else (
                local invTm = if (not isMirror) then (inverse tm) else (matrix3 1)
                local nv = m.numverts
                local nf = m.numfaces
                writeLong fs nv #unsigned
                for v = 1 to nv do (
                    local p = getVert m v
                    if not isMirror do p = p * invTm
                    writeFloat fs (p.x * unitScale)
                    writeFloat fs (p.z * unitScale)
                    writeFloat fs (-p.y * unitScale)
                )

                writeLong fs nf #unsigned
                for f = 1 to nf do (
                    local fv = getFace m f
                    if isMirror then (
                        writeLong fs ((fv.x as integer) - 1) #unsigned
                        writeLong fs ((fv.z as integer) - 1) #unsigned
                        writeLong fs ((fv.y as integer) - 1) #unsigned
                    ) else (
                        writeLong fs ((fv.x as integer) - 1) #unsigned
                        writeLong fs ((fv.y as integer) - 1) #unsigned
                        writeLong fs ((fv.z as integer) - 1) #unsigned
                    )
                )
                for f = 1 to nf do (
                    local mid = 1
                    try (mid = getFaceMatID m f) catch (mid = 1)
                    writeLong fs mid #unsigned
                )
                for f = 1 to nf do (
                    local sg = 0
                    try (sg = getFaceSmoothGroup m f) catch (sg = 0)
                    writeLong fs sg #unsigned
                )

                local hasUv = false
                try (hasUv = (meshop.getMapSupport m 1) and (meshop.getNumMapVerts m 1) > 0) catch (hasUv = false)
                if hasUv then (
                    local ntv = meshop.getNumMapVerts m 1
                    writeLong fs ntv #unsigned
                    for t = 1 to ntv do (
                        local uv = meshop.getMapVert m 1 t
                        writeFloat fs uv.x
                        writeFloat fs (1.0 - uv.y)
                    )
                    for f = 1 to nf do (
                        local tf = meshop.getMapFace m 1 f
                        if isMirror then (
                            writeLong fs ((tf.x as integer) - 1) #unsigned
                            writeLong fs ((tf.z as integer) - 1) #unsigned
                            writeLong fs ((tf.y as integer) - 1) #unsigned
                        ) else (
                            writeLong fs ((tf.x as integer) - 1) #unsigned
                            writeLong fs ((tf.y as integer) - 1) #unsigned
                            writeLong fs ((tf.z as integer) - 1) #unsigned
                        )
                    )
                ) else (
                    writeLong fs 0 #unsigned
                )
                delete m
            )
        )
    )

    fclose fs
    return true
)
