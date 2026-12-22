// Compile this short, fixed shader once with the system Metal driver. The
// app and standalone Swift preview can share it without a separate metallib.
extension WaveformRenderer {
    static let material = #"""
    #include <metal_stdlib>
    using namespace metal;

    struct Vertex {
        float4 position [[position]];
        float4 ambient;
        float4 masking;
    };

    // Interpolate between adjacent cross sections with continuous tangents.
    float4 section(constant float4 *s, float p, int count) {
        int i = min(int(p), count - 1);
        float t = p - i;
        float4 a = s[max(0, i-1)], b = s[i], c = s[i+1], d = s[min(count, i+2)];
        return b + 0.5f*t*(c-a + t*(2*a-5*b+4*c-d + t*(3*(b-c)+d-a)));
    }

    vertex Vertex sectionVertex(
        uint id [[vertex_id]], constant float4 &dimensions [[buffer(0)]],
        constant float4 *ambient [[buffer(1)]], constant float4 *masking [[buffer(2)]]
    ) {
        float p = float(id >> 1) / 3.0f;
        Vertex v;
        v.position = float4(2*p/dimensions.z-1, (id & 1) ? 1.f : -1.f, 0, 1);
        v.ambient = section(ambient, p, int(dimensions.z));
        v.masking = section(masking, p, int(dimensions.z));
        return v;
    }

    float square(float x) { return x*x; }
    float glow(float x) { return exp2(-x*x); }

    float3 dye(float t, float x, float light, bool ambient) {
        float3 a = ambient ? float3(0.05,1.0,0.78) : float3(0.27,0.3,1.0);
        float3 b = ambient ? float3(0.08,0.32,1.0) : float3(0.90,0.33,0.98);
        return mix(a, b, saturate(x*0.75 + t*0.17 + 0.12 + 0.15*light));
    }

    // Fade fine threads into their average below pixel resolution. This
    // prevents the weave from flickering at folds and on lower-DPI displays.
    float3 silk(float t, float3 color, float z, float density) {
        if (abs(t) > 1.f) return 0;
        float coverage = smoothstep(0.f, 1.4f, (1-abs(t))*density);
        float edge = 0.075f / (1.075f-abs(t));
        float ridge = 0.5f + 0.5f*cos(t*30*M_PI_F);
        float threadLight = mix(0.26f, square(square(ridge)), smoothstep(22.f, 60.f, density));
        float highlight = glow((t+0.76f-0.17*z)*8) + 0.38f*glow((t-0.92f)*17);
        float3 tint = mix(color, float3(0.91,0.97,1.0), 0.24*highlight);
        float glint = 0.3*glow((t+0.785f-0.17*z)*78) + 0.16*glow((t-0.61f)*28);
        float sheen = pow(abs(z), 6.f)*0.12f;
        float diffuse = 0.112 + 0.28*edge + 0.22*highlight + 0.29*threadLight + glint + sheen;
        return tint * (0.775+0.225*z) * diffuse * coverage;
    }

    float3 ribbon(float4 s, float x, float y, float height, float scale, bool ambient, float4 style) {
        float radius = max(s.x, s.y);
        float power = smoothstep(0.002f, 0.26f, radius) * (0.3f + radius);
        float angle = s.z, arc = s.w;
        float front = s.x*height*sin(angle-arc);
        float back = s.y*height*sin(angle+arc);
        float center = (s.x+s.y)*0.5f*height*sin(angle);

        // A quadratic through the front, center and back of the projected
        // arc gives up to two visible surfaces at this pixel.
        float a = 0.5f*(front+back) - center;
        float b = 0.5f*(back-front);
        float df = (y-front)*rsqrt(1.f+square(dfdx(front)*scale));
        float db = (y-back)*rsqrt(1.f+square(dfdx(back)*scale));
        float slope = dfdx(center)*scale;
        float dc = (y-center)*rsqrt(1.f+square(slope));
        float3 lead = dye(-1,x,sin(angle-arc),ambient);
        float3 tail = dye(1,x,sin(angle+arc),ambient);
        float3 base = dye(0,x,sin(angle),ambient);
        float3 color = base*glow(dc/(16.f+abs(b)))*0.07f;
        color += lead*(0.085f*glow(df/4)+0.051f*glow(df/20));
        color += tail*(0.042f*glow(db/5)+0.039f*glow(db/15));

        // Widen the contour with Increase Contrast. Break the violet edge
        // into dashes when the colors alone would be ambiguous.
        float contrast = 1.f + style.x*0.6f;
        float dash = !ambient && style.y > 0 ? smoothstep(-0.25f, 0.25f, cos(x*82*M_PI_F)) : 1;
        float grazing = pow(abs(sin(angle-arc)),6.f);
        float rim = glow(df/(0.34f*contrast+0.38f/scale));
        color += mix(lead,float3(1),0.22+0.46*grazing)*rim*0.8f*dash;
        color += mix(tail,float3(1),0.22)*glow(db/(0.24f*contrast+0.37f/scale))*0.68f*dash;

        float det = b*b - 4.f*a*(center-y);
        float crest = glow(det/(abs(a)*3.2+0.01));
        float fold = smoothstep(0.f,0.25f,1.f-abs(b)/max(abs(2*a), 0.0001f));
        color += mix(base,float3(1),0.45)*crest*0.76*fold;
        if (det >= 0) {
            float root = sqrt(det);
            float density = root * scale * rsqrt(1.f+square(slope));
            float q = -0.5f*(b+copysign(root,b));
            float u = abs(q) > 0.0001f ? (center-y)/q : 0;
            float v = abs(a) > 0.0001f ? q/a : 2;
            color += silk(u, dye(u,x,sin(angle),ambient), cos(angle+u*arc), density);
            color += silk(v, dye(v,x,sin(angle),ambient), cos(angle+v*arc), density);
        }
        return color * power;
    }

    fragment float4 ribbonLight(
        Vertex v [[stage_in]], constant float4 &dimensions [[buffer(0)]], constant float4 &style [[buffer(1)]]
    ) {
        float x = v.position.x/dimensions.x;
        float scale = dimensions.w;
        float y = (dimensions.y/2.f-v.position.y)/scale;
        float height = 0.43f*dimensions.y/scale;
        float3 ambient = ribbon(v.ambient,x,y,height,scale,true,style);
        float3 masking = ribbon(v.masking,x,y,height,scale,false,style);
        float focus = style.z >= 0 ? 0.75f+0.75f*glow((x-style.z)*17.f) : 1;
        // Let scattered light fall away outside the largest possible fold.
        // Otherwise the glow ends abruptly at the edge of the Metal view.
        float falloff = 1.f - smoothstep(0.39f, 0.50f, abs(y)*scale/dimensions.y);
        float3 color = saturate((ambient+masking)*focus) * falloff;
        return float4(color, max(max(color.r, color.g), color.b));
    }
    """#
}
