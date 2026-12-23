 #pragma once
 #include <vector>
 #include <cstdint>

namespace donut::engine
{
    constexpr uint32_t INVALID = 0xFFFFFFFF;

    struct Face
    {
        std::vector<uint32_t> halfEdges; // Half-edges making up this face
    };

    struct HalfEdge
    {
        uint32_t vert;
        uint32_t twin;  // Index of the twin half-edge
        uint32_t next;  // Index of the next half-edge
        uint32_t face;  // Index of the face this half-edge belongs to
    };
}
