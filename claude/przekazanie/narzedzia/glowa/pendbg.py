exec(open('penh.py').read().split('rig.animation_data_create()')[0])
rig.animation_data_create()
rc = np.array([v.co[:] for v in body.data.vertices]) / 0.2453
for name in ('bite', 'alert-loop', 'stagger', 'claws'):
    a = bpy.data.actions[name]
    rig.animation_data.action = a
    if a.slots: rig.animation_data.action_slot = a.slots[0]
    f0, f1 = (int(x) for x in a.frame_range)
    acc = {}
    for f in range(f0, f1 + 1, 3):
        sc.frame_set(f)
        for k, v in inside().items():
            for i, d in v.items():
                if i not in rest[k]:
                    acc[(k, i)] = max(acc.get((k, i), (0, 0)), (d, f))
    top = sorted(acc.items(), key=lambda kv: -kv[1][0])
    print('PEN', name, len(acc))
    for (k, i), (d, f) in top[:40:4]:
        print('PEN   ', k, 'part', part[i], dom[i], 'rest', body.data.vertices[i].co[:], '%.0fmm f%d' % (d * 1000, f))
