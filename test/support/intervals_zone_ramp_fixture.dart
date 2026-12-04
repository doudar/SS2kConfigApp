// Independent synthetic Intervals payload; no account or customer data.
Map<String, dynamic> cooldownEvent({
  Object? resolved = const {'start': 157, 'end': 76},
  Object? ftp = 174,
}) => {
  'name': 'Synthetic descending cooldown',
  'type': 'Ride',
  'workout_doc': {
    'ftp': ftp,
    'steps': [
      {
        'duration': 60,
        'power': {'value': 3, 'units': 'power_zone'},
        '_power': {'value': 144},
      },
      {
        'reps': 2,
        'steps': [
          {
            'duration': 240,
            'ramp': true,
            'cooldown': true,
            'power': {'start': 3, 'end': 1, 'units': 'power_zone'},
            '_power': resolved,
          },
          {
            'duration': 60,
            'power': {'value': 3, 'units': 'power_zone'},
            '_power': {'value': 144},
          },
        ],
      },
    ],
  },
};
