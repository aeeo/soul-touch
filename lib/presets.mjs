/** Current operation-sequence presets; validation decides whether they can be enabled together. */
export const PRESETS = [
  {
    "id": "window-switcher",
    "trigger": {
      "fingers": 4,
      "region": "any",
      "operations": [
        {
          "press": "any",
          "systemPress": "any",
          "long": false,
          "swipe": true,
          "directions": [
            "left",
            "right"
          ]
        }
      ]
    },
    "action": {
      "type": "switcher"
    }
  },
  {
    "id": "mission-control",
    "trigger": {
      "fingers": 4,
      "region": "any",
      "operations": [
        {
          "press": "any",
          "systemPress": "any",
          "long": false,
          "swipe": true,
          "directions": [
            "up"
          ]
        }
      ]
    },
    "action": {
      "type": "system",
      "name": "missionControl"
    }
  },
  {
    "id": "app-expose",
    "trigger": {
      "fingers": 4,
      "region": "any",
      "operations": [
        {
          "press": "any",
          "systemPress": "any",
          "long": false,
          "swipe": true,
          "directions": [
            "down"
          ]
        }
      ]
    },
    "action": {
      "type": "system",
      "name": "appExpose"
    }
  },
  {
    "id": "show-desktop",
    "trigger": {
      "fingers": 4,
      "region": "any",
      "operations": [
        {
          "press": "hard",
          "systemPress": "any",
          "long": false,
          "swipe": false,
          "directions": []
        }
      ]
    },
    "action": {
      "type": "system",
      "name": "showDesktop"
    }
  },
  {
    "id": "tab-next",
    "trigger": {
      "fingers": 3,
      "region": "any",
      "operations": [
        {
          "press": "any",
          "systemPress": "any",
          "long": false,
          "swipe": true,
          "directions": [
            "left"
          ]
        }
      ]
    },
    "action": {
      "type": "shortcut",
      "keys": "ctrl+tab"
    }
  },
  {
    "id": "tab-prev",
    "trigger": {
      "fingers": 3,
      "region": "any",
      "operations": [
        {
          "press": "any",
          "systemPress": "any",
          "long": false,
          "swipe": true,
          "directions": [
            "right"
          ]
        }
      ]
    },
    "action": {
      "type": "shortcut",
      "keys": "ctrl+shift+tab"
    }
  },
  {
    "id": "corner-screenshot",
    "trigger": {
      "fingers": 1,
      "region": "top-right",
      "operations": [
        {
          "press": "light",
          "systemPress": "any",
          "long": false,
          "swipe": false,
          "directions": []
        }
      ]
    },
    "action": {
      "type": "system",
      "name": "screenshotArea"
    }
  },
  {
    "id": "media-corner",
    "trigger": {
      "fingers": 1,
      "region": "top-left",
      "operations": [
        {
          "press": "light",
          "systemPress": "any",
          "long": false,
          "swipe": false,
          "directions": []
        },
        {
          "press": "light",
          "systemPress": "any",
          "long": false,
          "swipe": false,
          "directions": []
        }
      ]
    },
    "action": {
      "type": "system",
      "name": "playPause"
    }
  }
];
