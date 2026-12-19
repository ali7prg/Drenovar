// Cosine-weighted hemispherical visibility, in the building's local space.
// The stream has one position and normal per nonindexed triangle vertex.
// No sunlight direction or neighbouring property is baked into this map.
#include <embree4/rtcore.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <vector>

struct Point {
    float x, y, z;
    Point operator+(Point b) const { return {x+b.x, y+b.y, z+b.z}; }
    Point operator-(Point b) const { return {x-b.x, y-b.y, z-b.z}; }
    Point operator*(float s) const { return {x*s, y*s, z*s}; }
    float length() const { return std::sqrt(x*x+y*y+z*z); }
    Point normalized() const { return *this * (1.f/std::max(length(), 1.e-7f)); }
    Point cross(Point b) const { return {y*b.z-z*b.y, z*b.x-x*b.z, x*b.y-y*b.x}; }
};
static_assert(sizeof(Point) == 12);

constexpr int samples = 128;
using Directions = std::array<Point, samples>;

Directions hemisphere() {
    Directions result;
    for (int k=0; k<samples; ++k) {
        const float d = (k+0.5f) / samples;
        const float angle = k * 2.39996323f;
        result[k] = {std::sqrt(d)*std::cos(angle), std::sqrt(d)*std::sin(angle), std::sqrt(1.f-d)};
    }
    return result;
}

uint8_t visibility(RTCScene scene, const Directions& dirs, Point p, Point n, Point middle) {
    // Move the test point just onto this side of a shared edge. An
    // unshifted ray through a bevel edge can hit the back of the next face.
    const Point inward = middle-p;
    const Point at = p + inward.normalized() * std::min(0.028f, 0.28f * inward.length()) + n * 0.0075f;
    const Point up = std::abs(n.y) > 0.98f ? Point{0,0,1} : Point{0,1,0};
    const Point u = up.cross(n).normalized();
    const Point v = n.cross(u);
    constexpr float radius = 2.25f;
    float obscured = 0;
    RTCRayHit ray{};
    ray.ray.org_x = at.x;
    ray.ray.org_y = at.y;
    ray.ray.org_z = at.z;
    ray.ray.tnear = 0.002f;
    ray.ray.mask = 0xffffffff;
    for (auto d: dirs) {
        const Point w = u*d.x + v*d.y + n*d.z;
        ray.ray.dir_x = w.x;
        ray.ray.dir_y = w.y;
        ray.ray.dir_z = w.z;
        ray.ray.tfar = radius;
        ray.hit.geomID = RTC_INVALID_GEOMETRY_ID;
        rtcIntersect1(scene, &ray);
        const float weight = 1.f - ray.ray.tfar/radius;
        obscured += weight*weight;
    }
    return uint8_t(std::round(255.f*std::clamp(1.f - obscured/samples, 0.f, 1.f)));
}

int main(int argc, char** argv) {
    if (argc != 3) {
        std::cerr << "Usage: ambient faces.bin ambient.bin\n";
        return 2;
    }
    std::ifstream input(argv[1], std::ios::binary);
    std::ofstream out(argv[2], std::ios::binary);
    if (!input || !out) return 3;
    RTCDevice device = rtcNewDevice("threads=1");
    if (!device) return 4;
    const Directions dirs = hemisphere();
    uint32_t count;
    int models = 0, total = 0;
    while (input.read(reinterpret_cast<char*>(&count), 4)) {
        if (!count || count%3 || count>10000000) return 5;
        std::vector<Point> positions(count), normals(count);
        for (auto stream: {positions.data(), normals.data()}) {
            if (!input.read(reinterpret_cast<char*>(stream), count*sizeof(Point))) return 6;
        }
        RTCScene scene = rtcNewScene(device);
        RTCGeometry model = rtcNewGeometry(device, RTC_GEOMETRY_TYPE_TRIANGLE);
        // Pad the last position for Embree's aligned input buffer.
        positions.emplace_back();
        rtcSetSharedGeometryBuffer(model, RTC_BUFFER_TYPE_VERTEX, 0,
            RTC_FORMAT_FLOAT3, positions.data(), 0, sizeof(Point), count);
        auto idx = static_cast<uint32_t*>(rtcSetNewGeometryBuffer(model, RTC_BUFFER_TYPE_INDEX, 0,
            RTC_FORMAT_UINT3, sizeof(uint32_t)*3, count/3));
        for (uint32_t i=0; i<count; ++i) idx[i]=i;
        rtcCommitGeometry(model);
        rtcAttachGeometry(scene, model);
        rtcReleaseGeometry(model);
        rtcCommitScene(scene);
        if (rtcGetDeviceError(device) != RTC_ERROR_NONE) return 7;
        std::vector<uint8_t> result(count);
        #pragma omp parallel for schedule(dynamic, 96)
        for (uint32_t t=0; t<count; t+=3) {
            const Point centre = (positions[t]+positions[t+1]+positions[t+2])*(1.f/3.f);
            for (int j=0; j<3; ++j)
                result[t+j]=visibility(scene, dirs, positions[t+j], normals[t+j].normalized(), centre);
        }
        out.write(reinterpret_cast<char*>(result.data()), count);
        rtcReleaseScene(scene);
        total += count;
        if (++models%5==0) std::cout << models << " models, " << total << " samples\n" << std::flush;
    }
    rtcReleaseDevice(device);
    return out && input.eof() && !input.gcount() && models>0 ? 0 : 8;
}
