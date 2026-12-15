// Earth Time Trial UI app: a thin view. It sends commands to the GE extension
// and shows the state it is told on the EarthTimeTrialState and
// EarthTimeTrialRoutes events.
angular.module('beamng.apps')
.directive('earthTimeTrial', [function () {
  return {
    templateUrl: '/ui/modules/apps/EarthTimeTrial/app.html',
    replace: true,
    restrict: 'EA',
    scope: true,
    link: function (scope, element) {
      function call (fn) {
        var args = Array.prototype.slice.call(arguments, 1).map(function (a) {
          return bngApi.serializeToLua(a)
        })
        bngApi.engineLua('extensions.earthTimeTrial.' + fn + '(' + args.join(',') + ')')
      }

      scope.s = { mode: 'unavailable' }
      scope.routes = []
      scope.form = { name: '', circuit: false, cpType: 1 }
      scope.formSynced = false   // has the form been taken from the extension yet?
      scope.settingsForm = {}
      scope.settingsSynced = false   // the same, for the settings dialog

      scope.$on('EarthTimeTrialState', function (event, data) {
        scope.$evalAsync(function () {
          scope.s = data || { mode: 'unavailable' }
          // The route creation form is kept in the extension too: the game can
          // recreate this app mid-route, which would otherwise lose what was
          // typed. Take it from there once per route, then keep typing locally.
          // (another route, without leaving: Clone goes straight on to edit the copy)
          var formFor = scope.s.mode === 'recording' && scope.s.recorder ? (scope.s.recorder.editingId || 'new') : null
          if (scope.s.mode !== 'recording' || formFor !== scope.formFor) {
            scope.formSynced = false
          }
          scope.formFor = formFor
          if (scope.s.mode === 'recording' && !scope.formSynced) {
            var f = scope.s.recorder && scope.s.recorder.form
            if (f) scope.form = { name: f.name || '', circuit: !!f.circuit, cpType: f.cpType || 1 }
            scope.formSynced = true
          }
          // editing a checkpoint: show its position in the text field when the
          // dialog opens or it's moved from the car or the GPS (rev)
          var ed = scope.s.mode === 'recording' && scope.s.recorder && scope.s.recorder.edit
          var edKey = ed ? ed.index + ':' + ed.rev : null
          if (ed && edKey !== scope.editKey) {
            scope.editForm.text = ed.point.lat.toFixed(6) + ', ' + ed.point.lon.toFixed(6)
            if (!scope.editKey || scope.editKey.split(':')[0] !== String(ed.index)) scope.editForm.advanced = false
          }
          if (ed) showAdvanced(ed.point, ed)
          scope.editKey = edKey
          // a checkpoint added: scroll the checkpoint list to the end, so the new one shows
          // (not for the ones a route opens with, to edit it: then the list starts at the top)
          var count = (scope.s.mode === 'recording' && scope.s.recorder && scope.s.recorder.checkpoints)
            ? scope.s.recorder.checkpoints.length : 0
          if (scope.s.mode === 'recording' && !scope.cpSeen) {
            scope.cpSeen = true
            scope.cpCount = count
          }
          if (scope.s.mode !== 'recording') scope.cpSeen = false
          // (only one added at the end: one inserted part way keeps its place in view below)
          var cps = count ? scope.s.recorder.checkpoints : null
          var lastKey = cps ? cps[count - 1].lat + ',' + cps[count - 1].lon : null
          if (count > (scope.cpCount || 0) && lastKey !== scope.cpLastKey) {
            setTimeout(function () {
              var list = element[0].querySelector('.ett-body-recording-cp-list')
              if (list) list.scrollTop = list.scrollHeight
            }, 0)
          }
          // one inserted (Insert Checkpoint): its row lights up, then fades back
          if (scope.insertPending && count > (scope.cpCount || 0) && lastKey === scope.cpLastKey) {
            scope.flashRow = scope.insertPending   // (leg i: the new checkpoint is row i, from 0)
            clearTimeout(scope.flashTimer)
            scope.flashTimer = setTimeout(function () { scope.$evalAsync(function () { scope.flashRow = null }) }, 2000)
          }
          if (count !== (scope.cpCount || 0)) scope.insertPending = null
          scope.cpCount = count
          scope.cpLastKey = lastKey
          // driving along the route: when the leg the car is on changes (a
          // checkpoint passed), scroll the list so the checkpoint it's past, the
          // Insert Checkpoint row and the one after show
          var leg = count ? scope.s.recorder.insertAfter : null
          if (leg && leg !== scope.legShown) {
            setTimeout(function () {
              var list = element[0].querySelector('.ett-body-recording-cp-list')
              var row = list && list.querySelector('li.insert')
              if (!row) return
              var prev = row.previousElementSibling, next = row.nextElementSibling || row
              var box = list.getBoundingClientRect()
              var top = (prev || row).getBoundingClientRect().top - box.top + list.scrollTop
              var bottom = next.getBoundingClientRect().bottom - box.top + list.scrollTop
              var pad = 4   // the list's own padding, top and bottom
              // (the one after wins, should the list be too short for all three)
              if (top - pad < list.scrollTop) list.scrollTop = Math.max(0, top - pad)
              if (bottom + pad > list.scrollTop + list.clientHeight) list.scrollTop = bottom + pad - list.clientHeight
            }, 0)
          }
          scope.legShown = leg || null
          // too few checkpoints for a circuit (one was removed): back to a sprint
          if (scope.s.mode === 'recording' && scope.s.recorder && !scope.s.recorder.canCircuit) {
            scope.form.circuit = false
          }
          // the settings dialog: take its unsaved values once per opening
          if (!(scope.s.settings && scope.s.settings.open)) {
            scope.settingsSynced = false
          } else if (!scope.settingsSynced) {
            scope.settingsForm = angular.copy(scope.s.settings.draft || {})
            scope.settingsWidth = { text: widthText(scope.settingsForm.checkpointWidth), bad: false }
            scope.settingsDistance = { text: distanceText(scope.settingsForm.barrierDistance), bad: false }
            scope.settingsPlanner = { text: plannerText(scope.settingsForm.devBarrierPlanner), bad: false }
            scope.settingsSynced = true
          }
        })
      })
      scope.$on('EarthTimeTrialRoutes', function (event, data) {
        scope.$evalAsync(function () { scope.routes = Array.isArray(data) ? data : [] })
      })

      // Commands
      // The header's tabs: 'new', 'routes', 'settings'. Pressing the open one
      // closes it (the extension keeps which is open).
      scope.toggleTab = function (tab) {
        var go = function () {
          if (tab === 'new' && scope.s.tab !== 'new') {
            scope.form = { name: '', circuit: false, cpType: 1 }
            scope.formSynced = true
          }
          if (tab === 'settings') scope.settingsSynced = false
          call('toggleTab', tab)
        }
        // another tab while making or editing a route leaves it: with
        // unsaved changes, ask first (as Cancel does)
        if (scope.s.mode === 'recording' && tab !== scope.s.tab && scope.canSave()) return askDiscard(go)
        go()
      }
      // The tab bar goes on the side facing the middle of the screen: left
      // when the app is on the right half, right when it's on the left. The
      // app can be moved in the UI editor, so check now and again.
      scope.tabSide = 'left'
      function placeTabs () {
        var r = element[0].getBoundingClientRect()
        var side = (r.left + r.width / 2) > window.innerWidth / 2 ? 'left' : 'right'
        if (side !== scope.tabSide) scope.$evalAsync(function () { scope.tabSide = side })
      }
      setTimeout(placeTabs, 0)
      var sideTimer = setInterval(placeTabs, 1000)
      window.addEventListener('resize', placeTabs)
      scope.$on('$destroy', function () {
        clearInterval(sideTimer)
        window.removeEventListener('resize', placeTabs)
      })
      // the nav bar is off once a run is started (staged or running), and
      // while BeamNG.Earth isn't there (the waiting message)
      scope.tabsOff = function () {
        if (scope.s.mode === 'unavailable') return true
        var r = scope.s.mode === 'run' && scope.s.run
        return !!r && (r.state === 'staged' || r.state === 'running')
      }
      // Home's ? button: the help page; Back to Home
      scope.openHelp = function () { call('openHelp') }
      scope.closeHelp = function () { call('closeHelp') }
      // the help page's [copy]: the extension puts the link on the clipboard;
      // [copied] for a moment
      scope.copiedLink = null
      var copiedTimer
      scope.copyLink = function (name) {
        call('copyLink', name)
        scope.copiedLink = name
        clearTimeout(copiedTimer)
        copiedTimer = setTimeout(function () { scope.$evalAsync(function () { scope.copiedLink = null }) }, 2000)
      }
      // the home panel's collapse button: only the nav bar stays; any tab reopens it
      scope.collapse = function () { call('collapse') }
      scope.newRoute = function () {
        scope.form = { name: '', circuit: false, cpType: 1 }
        scope.formSynced = true
        call('newRoute')
      }
      scope.formChanged = function () {
        call('setRouteForm', scope.form.name || '', !!scope.form.circuit, scope.form.cpType || 1)
      }
      // the route's kind of checkpoint: 1 Simple (cylinders), 2 Gates
      // Changing it asks first: on a saved route, away from its saved kind
      // (saving then clears its times and map); on a new route, once it has
      // checkpoints (placed for the other kind)
      var CP_TYPE_NAMES = { 1: 'Simple', 2: 'Gates' }
      scope.setCpType = function (t) {
        if ((scope.form.cpType || 1) === t) return
        var change = function () {
          scope.form.cpType = t
          scope.formChanged()
        }
        var r = scope.s.recorder || {}
        var detail = null
        if (r.editing) {
          if (t !== r.savedCpType) detail = "Saving will clear this route's times, splits, history and route map."
        } else if (r.checkpoints && r.checkpoints.length) {
          detail = t === 2
            ? 'Checkpoints already placed may need moving: a gate lies across the road at its checkpoint\'s heading.'
            : 'Checkpoints already placed may need moving: a simple checkpoint is a circle passed from any direction.'
        }
        if (!detail) return change()
        scope.confirm({
          title: 'Change checkpoints',
          text: 'Change to ' + CP_TYPE_NAMES[t] + '?',
          detail: detail,
          okLabel: 'Change',
          ok: change
        })
      }
      // Leaving a route being made or edited with unsaved changes (what Save
      // would save, canSave), by Cancel or another tab, asks first
      function askDiscard (leave) {
        var editing = !!(scope.s.recorder && scope.s.recorder.editing)
        scope.confirm({
          title: 'Unsaved changes',
          text: 'Discard your changes?',
          detail: editing ? 'The route stays as it was last saved.' : "This route won't be saved.",
          okLabel: 'Discard', danger: true,
          ok: leave
        })
      }
      scope.cancelRecording = function () {
        var leave = function () { call('cancelRecording') }
        if (!scope.canSave()) return leave()
        askDiscard(leave)
      }
      scope.addFromCar = function () { call('addCheckpointFromCar') }
      scope.addFromGps = function () { call('addCheckpointFromGps') }
      // Insert Checkpoint: at the car, on leg i (between checkpoints i and i + 1, from 1)
      scope.insertFromCar = function (i) { scope.insertPending = i; call('insertCheckpointFromCar', i) }
      scope.removeCheckpoint = function (i) { call('removeCheckpoint', i + 1) }

      // The dialog over the panel. Generic: modal() describes what's open, or
      // nothing: { kind, title, okLabel, cancelLabel, ok(), cancel(), okDisabled,
      // text (kind 'confirm') }. Its state lives in the extension, so it comes
      // back if the game recreates the app.
      scope.editForm = { text: '' }
      var editModal = {
        kind: 'editCheckpoint', okLabel: 'Update',
        ok: function () { call('applyEdit') },
        cancel: function () { call('cancelEdit') }
      }
      // A gate's edit (a route of gates) shows over the checkpoint list instead
      scope.gateEdit = function () {
        var e = scope.s.mode === 'recording' && scope.s.recorder && scope.s.recorder.edit
        return (e && (scope.form.cpType || 1) === 2) ? e : null
      }
      scope.applyGateEdit = function () { call('applyEdit') }
      scope.lookAt = function (i) { if (!scope.lookFar()) call('lookAtCheckpoint', i) }   // (i from 1, as the edit's index)
      // the checkpoint's further from the car than checkpoints are drawn: nothing
      // to look at (the eye disabled; back to the camera still works)
      scope.lookFar = function () {
        var r = scope.s.recorder
        return !!(r && !r.looking && r.editDistance != null && r.editDistance > r.drawDistance)
      }
      // the gate's further from the car than checkpoints are drawn: its controls disabled
      scope.gateFar = function () {
        var r = scope.s.recorder
        return !!(r && r.editDistance != null && r.editDistance > r.drawDistance)
      }
      scope.cancelGateEdit = function () { nudgeStop(); call('cancelEdit') }
      // A gate's edit, its buttons: a press nudges the draft one step (0.1 m,
      // or 0.1 degrees); held, after NUDGE_DELAY it repeats every NUDGE_TICK,
      // the step doubling every NUDGE_DOUBLE up to the field's cap (per tick)
      var NUDGE_STEP = 0.1, NUDGE_DELAY = 400, NUDGE_TICK = 80, NUDGE_DOUBLE = 600   // ms
      var NUDGE_CAP = { heading: 5, forward: 1, right: 1, width: 0.5, alt: 0.5 }   // about 60 deg/s, 12 m/s, 6 m/s
      var nudging = null
      function nudgeOnce (what, dir, held) {
        var step = Math.min(NUDGE_CAP[what], NUDGE_STEP * Math.pow(2, held / NUDGE_DOUBLE))
        call('nudgeEdit', what, dir * Math.round(step * 10) / 10)
      }
      function nudgeStop () {
        if (!nudging) return
        clearTimeout(nudging.delay); clearInterval(nudging.tick)
        nudging = null
      }
      scope.nudgeStart = function (what, dir, ev) {
        if ((ev && ev.button) || scope.gateFar()) return   // (the left button only)
        nudgeStop()
        nudgeOnce(what, dir, 0)
        var n = nudging = {}
        n.delay = setTimeout(function () {
          var t0 = Date.now()
          n.tick = setInterval(function () {
            if (!scope.gateEdit() || scope.gateFar()) return nudgeStop()
            nudgeOnce(what, dir, Date.now() - t0)
          }, NUDGE_TICK)
        }, NUDGE_DELAY)
      }
      scope.nudgeStop = nudgeStop
      document.addEventListener('mouseup', nudgeStop)
      scope.$on('$destroy', function () { nudgeStop(); document.removeEventListener('mouseup', nudgeStop) })
      scope.resetEditPosition = function () { call('resetEditPosition') }
      // the padlock: the eye's camera locked on the checkpoint, or free (only while the eye's looking)
      scope.toggleLookLock = function () {
        if (!scope.s.recorder.looking) return
        call('setLookLocked', !scope.s.recorder.lookLocked)
      }
      // the gate edit's Height: nothing to nudge until the checkpoint has a height
      scope.editHasAlt = function () {
        var e = scope.gateEdit()
        return !!(e && typeof e.point.alt === 'number' && !e.point.needsAlt)
      }
      scope.modal = function () {
        var e = scope.s.mode === 'recording' && scope.s.recorder && scope.s.recorder.edit
        // a question asked from the edit dialog (its warp link) shows over it, the edit back after
        if (e && !scope.gateEdit() && !scope.confirmBox) {
          editModal.title = 'Edit ' + scope.checkpointLabel(e.index - 1)
          editModal.okDisabled = !!(e.error || e.fieldError)
          return editModal
        }
        // Import: nothing to import until something's pasted
        if (scope.confirmBox && scope.confirmBox.kind === 'import') {
          scope.confirmBox.okDisabled = !(scope.transfer.text || '').trim()
        }
        return scope.confirmBox
      }
      // A plain question in the dialog, kept here (nothing to lose if the
      // game recreates the app). opts: { title, warn (a first line in yellow),
      // text, detail, okLabel, cancelLabel, danger (a red OK, for one that
      // loses something), ok }
      scope.confirmBox = null
      scope.confirm = function (opts) {
        scope.confirmBox = {
          kind: 'confirm', title: opts.title, warn: opts.warn, text: opts.text, detail: opts.detail,
          okLabel: opts.okLabel || 'OK', cancelLabel: opts.cancelLabel, danger: !!opts.danger,
          ok: function () { scope.confirmBox = null; opts.ok() },
          cancel: function () { scope.confirmBox = null }
        }
      }
      // Delete on a route's page: delete it, and everything it holds?
      scope.askDelete = function (r) {
        scope.confirm({
          title: 'Delete route',
          text: 'Delete ' + r.name + '?',
          detail: 'Its best times, splits, run history and route map will be lost too. This can\'t be undone.',
          okLabel: 'Delete', danger: true,
          ok: function () { call('deleteRoute', r.id) }
        })
      }
      // Delete on Edit Route: the route being edited, by the name it's saved as
      scope.deleteEdited = function () {
        var rec = scope.s.recorder
        if (!rec || !rec.editingId) return
        scope.askDelete({ id: rec.editingId, name: (rec.saved && rec.saved.name) || 'this route' })
      }
      // Edit Route with unsaved changes: Clone and Export work on the route as
      // saved, so their dialogs say so first
      function unsavedWarning (what) {
        return scope.canSave() ? 'You have unsaved changes: ' + what : null
      }
      // Reset Map on Edit Route: the route as saved loses its map and barrier
      // plan, made again on its next clean run; its times and any unsaved
      // changes stay
      scope.askResetMap = function () {
        var rec = scope.s.recorder
        if (!rec || !rec.editingId || !rec.mapped) return
        scope.confirm({
          title: 'Reset Route Map',
          text: 'Clear the route map and barrier plan of ' + ((rec.saved && rec.saved.name) || 'this route') + '?',
          detail: "They're made again on its next clean run. Its times are kept.",
          okLabel: 'Reset', danger: true,
          ok: function () { call('resetRouteMap') }
        })
      }
      // Clone on Edit Route: a copy of the route as saved, then edit the copy
      scope.askClone = function () {
        var rec = scope.s.recorder
        if (!rec || !rec.editingId) return
        scope.confirm({
          title: 'Clone Route',
          warn: unsavedWarning("they won't be in the clone, and will be lost."),
          text: 'Clone ' + ((rec.saved && rec.saved.name) || 'this route') + '?',
          detail: 'A copy of the route as saved, with its route map but not its times, opens in Edit Route.',
          okLabel: 'Clone',
          ok: function () { call('cloneRoute') }
        })
      }
      // a checkpoint's name in the list: warp there?
      scope.askWarp = function (i) {
        var g = scope.s.recorder && scope.s.recorder.checkpoints[i]
        if (!g) return
        var ed = scope.s.recorder.edit
        if (ed && ed.index === i + 1) g = ed.point   // (being edited: where its draft is)
        var name = scope.checkpointLabel(i)
        scope.confirm({
          title: 'Warp to ' + name,
          text: 'Warp your vehicle to ' + (i === 0 ? 'the start' : 'Checkpoint ' + i) + '?',
          detail: g.lat.toFixed(6) + ', ' + g.lon.toFixed(6),
          okLabel: 'Warp',
          ok: function () { call('warpToCheckpoint', i + 1) }
        })
      }
      // a checkpoint's red X: remove it?
      scope.askRemove = function (i) {
        var g = scope.s.recorder && scope.s.recorder.checkpoints[i]
        if (!g) return
        var last = i === scope.s.recorder.checkpoints.length - 1
        scope.confirm({
          title: 'Remove ' + scope.checkpointLabel(i),
          text: 'Remove ' + (i === 0 ? 'the start' : 'Checkpoint ' + i) + '?',
          detail: last ? undefined : 'Later checkpoints are renumbered.',
          okLabel: 'Remove', danger: true,
          ok: function () { scope.removeCheckpoint(i) }
        })
      }
      // a circuit's flag on a checkpoint (Edit Route): make it the start?
      scope.askMakeStart = function (i) {
        if (!scope.s.recorder || !scope.s.recorder.checkpoints[i]) return
        scope.confirm({
          title: 'Move the start',
          text: 'Make this checkpoint the start',
          detail: 'Will reorder checkpoints, remove lap times and require a re-mapping',
          okLabel: 'Update',
          ok: function () { call('makeStart', i + 1) }
        })
      }
      // the flag buttons: only editing a saved circuit
      scope.canMoveStart = function () {
        return !!(scope.s.recorder && scope.s.recorder.editing && scope.form && scope.form.circuit && scope.s.recorder.canCircuit)
      }
      // the route page's Records: the Route Record page, and Back from it
      scope.openRecord = function () { call('openRecords') }
      scope.closeRecords = function () { call('closeRecords') }

      // The start cutscene (experimental): the game's UI stays on, so the app
      // hides everything else on the page while it plays: every sibling of
      // each element from the app up to the page's body, marked .ett-cut-hide
      // (visibility: hidden, so nothing moves), then unmarked. The app's own
      // panel hides by the .cutscene class; its title card shows.
      var cutHidden = []
      function hideOthers (on) {
        cutHidden.forEach(function (el) { el.classList.remove('ett-cut-hide') })
        cutHidden = []
        if (!on) return
        var el = element[0]
        while (el && el.parentElement && el !== document.body) {
          var kids = el.parentElement.children
          for (var i = 0; i < kids.length; i++) {
            var k = kids[i]
            if (k === el || /^(SCRIPT|STYLE|LINK|META)$/.test(k.tagName) || k.classList.contains('ett-cut-hide')) continue
            k.classList.add('ett-cut-hide')
            cutHidden.push(k)
          }
          el = el.parentElement
        }
      }
      scope.$watch(function () { return !!scope.s.cutscene }, hideOthers)
      scope.$on('$destroy', function () { hideOthers(false) })
      // a record's restart icon: change to its car, then to the start (ready)
      scope.raceWith = function (r) { if (r && r.avail && r.vehicle) call('raceWith', r.vehicle) }
      // its runs (a list from Lua: none, or {} if empty, is no runs)
      scope.recordRuns = function () {
        var r = scope.s.records && scope.s.records.runs
        return Array.isArray(r) ? r : []
      }
      // a run's date and time (ISO, UTC) in local time, day/month then the
      // time: "31/12 14:20"
      scope.fmtDate = function (iso) {
        var d = iso ? new Date(iso) : null
        if (!d || isNaN(d.getTime())) return ''
        var hh = ('0' + d.getHours()).slice(-2), mm = ('0' + d.getMinutes()).slice(-2)
        return d.getDate() + '/' + (d.getMonth() + 1) + ' ' + hh + ':' + mm
      }
      // Create Route's Import and Edit Route's Export: their dialogs, kept here
      // like the confirmations. The JSON is parsed and written here; the
      // extension checks an imported route (transfer.lua) and makes the export.
      // (transfer.error: why an import failed, shown under the box)
      scope.transfer = { text: '', withMap: false, done: false, error: null, file: '' }
      scope.importFiles = []
      scope.importRoute = function () {
        scope.transfer = { text: '', withMap: false, done: false, error: null, file: '' }
        scope.importFiles = []
        call('listImportFiles')   // the files there are to import, for its list
        scope.confirmBox = {
          kind: 'import', title: 'Import Route', okLabel: 'Import',
          ok: function () {
            var data
            try { data = JSON.parse(scope.transfer.text) } catch (e) {
              scope.transfer.error = 'Not valid JSON: ' + e.message
              return
            }
            scope.transfer.error = null
            // from a file in the import folder: it's deleted once imported
            call('importRoute', data, scope.transfer.file || null)   // the answer: EarthTimeTrialImport
          },
          cancel: function () { scope.confirmBox = null }
        }
      }
      // a file picked from the list: its JSON into the box, to look at and import
      // the file list closes on a click anywhere outside it, as a select's does
      function closeFiles (e) {
        if (!scope.transfer.filesOpen || (e.target.closest && e.target.closest('.import-file'))) return
        scope.$evalAsync(function () { scope.transfer.filesOpen = false })
      }
      element[0].addEventListener('mousedown', closeFiles)
      scope.$on('$destroy', function () { element[0].removeEventListener('mousedown', closeFiles) })
      scope.pickImportFile = function (name) {
        scope.transfer.file = name
        scope.transfer.filesOpen = false
        if (name) call('loadImportFile', name)
      }
      scope.exportRoute = function () {
        scope.transfer = { text: '', withMap: !!(scope.s.recorder && scope.s.recorder.measured), done: false, error: null,
                           saved: null, saving: false }
        scope.confirmBox = {
          kind: 'export', title: 'Export Route', okLabel: 'Export',
          warn: unsavedWarning("they won't be in the export."),
          ok: function () {
            var box = scope.confirmBox
            if (!scope.transfer.done) {
              call('exportRoute', !!scope.transfer.withMap)   // the answer: EarthTimeTrialExport
            } else {
              copyText(scope.transfer.text)
              box.okLabel = 'Copied'
              setTimeout(function () { scope.$evalAsync(function () { if (scope.confirmBox === box) box.okLabel = 'Copy' }) }, 2000)
            }
          },
          cancel: function () { scope.confirmBox = null }
        }
      }
      // A route as JSON: its fields in a set order (Lua's tables have none;
      // format just before the route map), lists that came as {} (Lua's empty tables) back to [], and
      // lists of numbers (and the points, [lat, lon] pairs) kept on one line,
      // so a route map's points don't take a line each.
      var ORDER = {
        route: ['name', 'type', 'cpType', 'createdAt', 'createdWith', 'estimatedDistance', 'checkpoints', 'format', 'trace', 'id', 'lastDriven'],
        checkpoint: ['lat', 'lon', 'alt', 'needsAlt', 'heading', 'width'],
        trace: ['recordedAt', 'length', 'climb', 'descent', 'minAlt', 'maxAlt', 'points', 'heights', 'checkpoints'],
        createdWith: ['mod', 'game', 'earth']
      }
      function ordered (o, keys) {
        var out = {}
        keys.forEach(function (k) { if (o[k] !== undefined && o[k] !== null) out[k] = o[k] })
        Object.keys(o).forEach(function (k) { if (!(k in out) && o[k] !== undefined && o[k] !== null) out[k] = o[k] })
        return out
      }
      function routeJson (d) {
        if (!d || typeof d !== 'object') return JSON.stringify(d)
        function list (v) { return Array.isArray(v) ? v : [] }
        var r = ordered(d, ORDER.route)
        r.checkpoints = list(r.checkpoints).map(function (c) { return ordered(c, ORDER.checkpoint) })
        if (r.createdWith) r.createdWith = ordered(r.createdWith, ORDER.createdWith)
        if (r.trace) {
          r.trace = ordered(r.trace, ORDER.trace)
          ;['points', 'heights', 'checkpoints'].forEach(function (k) { r.trace[k] = list(r.trace[k]) })
        }
        var flat = function (m) { return m.replace(/\s+/g, '') }
        return JSON.stringify(r, null, 2)
          .replace(/\[[-0-9.eE+,\s]*\]/g, flat)                 // [1, 2] and [] on one line
          .replace(/\[\s*(\[[-0-9.eE+,]*\],?\s*)+\]/g, flat)   // and the points: [[lat,lon],...]
      }
      scope.$on('EarthTimeTrialExport', function (event, a) {
        scope.$evalAsync(function () {
          var box = scope.confirmBox
          if (!box || box.kind !== 'export') return
          if (!a || a.error) { scope.transfer.error = (a && a.error) || 'Could not export the route'; return }
          scope.transfer.text = routeJson(a.data)
          scope.transfer.done = true
          box.okLabel = 'Copy'
          box.cancelLabel = 'Close'
        })
      })
      // Save to file: the JSON as shown, into the export folder (the answer:
      // EarthTimeTrialExportSaved, with its file name or why not)
      scope.saveExport = function () {
        scope.transfer.saving = true
        scope.transfer.error = null
        call('saveExportFile', scope.transfer.text)
      }
      scope.openExportFolder = function () { call('openExportFolder') }
      scope.$on('EarthTimeTrialExportSaved', function (event, a) {
        scope.$evalAsync(function () {
          if (!scope.confirmBox || scope.confirmBox.kind !== 'export') return
          scope.transfer.saving = false
          if (a && a.file) scope.transfer.saved = { file: a.file, folder: a.folder }
          else scope.transfer.error = (a && a.error) || 'Could not save the file'
        })
      })
      scope.$on('EarthTimeTrialImport', function (event, a) {
        scope.$evalAsync(function () {
          if (!scope.confirmBox || scope.confirmBox.kind !== 'import') return
          if (a && a.ok) scope.confirmBox = null   // saved: its page opens
          else scope.transfer.error = (a && a.error) || 'Could not import the route'
        })
      })
      scope.$on('EarthTimeTrialImportFiles', function (event, a) {
        scope.$evalAsync(function () { scope.importFiles = Array.isArray(a && a.files) ? a.files : [] })
      })
      scope.$on('EarthTimeTrialImportFile', function (event, a) {
        scope.$evalAsync(function () {
          if (!scope.confirmBox || scope.confirmBox.kind !== 'import' || !a || a.name !== scope.transfer.file) return
          if (a.error) { scope.transfer.error = a.error; return }
          scope.transfer.text = routeJson(a.data)
          scope.transfer.error = null
        })
      })
      // to the clipboard: the game's UI (Chromium) may not offer the
      // clipboard API, so the old way (select it, copy) first
      function copyText (text) {
        var ta = element[0].querySelector('textarea.route-text')
        if (ta) { ta.focus(); ta.select() }
        var ok = false
        try { ok = document.execCommand('copy') } catch (e) {}
        if (!ok && navigator.clipboard) navigator.clipboard.writeText(text).catch(function () {})
      }
      scope.editCheckpoint = function (i) { call('editCheckpoint', i + 1) }
      scope.editFrom = function (source) { call('setEditFrom', source) }
      // Advanced: the altitude and width in the player's units (m or ft), the heading in degrees
      function imperial () {
        var units = window.UiUnits
        try {
          var conv = units && units.length && units.length(1000)
          return !!conv && (conv.unit === 'mi' || conv.unit === 'ft')
        } catch (e) { return false }
      }
      scope.heightUnit = function () { return imperial() ? 'ft' : 'm' }
      var FT = 0.3048
      function showAdvanced (pt, ed) {
        var active = document.activeElement
        var inputs = element[0].querySelectorAll('.ett-modal .advanced input, .cp-edit .cp-grid input')
        var typing = Array.prototype.indexOf.call(inputs, active) >= 0
        if (typing) return   // don't overwrite what's being typed
        scope.editForm.alt = (typeof pt.alt === 'number' && !pt.needsAlt)
          ? String(Math.round((imperial() ? pt.alt / FT : pt.alt) * 10) / 10) : ''
        // (a gate's: the heading its gate shows, until one's set)
        var heading = (!pt.headingSet && ed && typeof ed.gateHeading === 'number') ? ed.gateHeading : (pt.heading || 0)
        scope.editForm.heading = String(Math.round(heading * 10) / 10)
        scope.editForm.width = typeof pt.width === 'number'
          ? String(Math.round((imperial() ? pt.width / FT : pt.width) * 10) / 10) : ''
      }
      scope.editFieldChanged = function (field) {
        var v = (scope.editForm[field] || '').trim()
        if ((field === 'alt' || field === 'width') && v !== '' && !isNaN(Number(v)) && imperial()) v = String(Number(v) * FT)
        call('setEditField', field, v)
      }
      scope.editTextChanged = function () {
        var m = /^\s*(-?\d+(?:\.\d+)?)\s*[, ]\s*(-?\d+(?:\.\d+)?)\s*$/.exec(scope.editForm.text || '')
        if (m) call('setEditText', m[1], m[2])
        else call('setEditText', 'x', 'x')   // not a position: the extension says so
      }
      scope.hasGpsCheckpoint = function () {
        var cps = (scope.s.recorder && scope.s.recorder.checkpoints) || []
        for (var i = 0; i < cps.length; i++) if (cps[i].fromGps) return true
        return false
      }
      // A checkpoint's name in the list: Start, then CP n (a circuit's Lap row,
      // back at the start, is drawn after them)
      scope.checkpointLabel = function (i) {
        if (i === 0) return 'Start'
        return 'CP ' + i
      }
      // Roughly how far along the route checkpoint i is, in m: the straight
      // lines from the start through each checkpoint up to it added up
      // (the whole sum is saved with the route: recorder.estimatedDistance)
      function legMetres (a, b) {
        var R = 6371000, rad = Math.PI / 180
        var dLat = (b.lat - a.lat) * rad, dLon = (b.lon - a.lon) * rad
        var h = Math.sin(dLat / 2) * Math.sin(dLat / 2) +
                Math.cos(a.lat * rad) * Math.cos(b.lat * rad) * Math.sin(dLon / 2) * Math.sin(dLon / 2)
        return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)))
      }
      scope.routeDistance = function (i) {
        var cps = (scope.s.recorder && scope.s.recorder.checkpoints) || []
        if (i < 1 || !cps[i]) return null
        var total = 0
        for (var k = 1; k <= i; k++) total += legMetres(cps[k - 1], cps[k])
        return total
      }
      // a circuit's lap: round all the checkpoints and back to the start
      scope.lapDistance = function () {
        var cps = (scope.s.recorder && scope.s.recorder.checkpoints) || []
        if (cps.length < 2) return null
        return scope.routeDistance(cps.length - 1) + legMetres(cps[cps.length - 1], cps[0])
      }
      // the whole route so far, for the footer: a circuit's lap, else to the
      // last checkpoint; 0 with only the start
      // the footer's figure: editing a mapped route whose checkpoints and type
      // are as saved, the length its map measured; else the straight-line
      // estimate, marked ~
      scope.distanceLabel = function () {
        var m = scope.s.recorder && scope.s.recorder.measured
        if (m && !m.cpsChanged && !!scope.form.circuit === m.circuit) return scope.fmtLong(m.length)
        return '~' + scope.fmtLong(scope.totalDistance())
      }
      scope.totalDistance = function () {
        var cps = (scope.s.recorder && scope.s.recorder.checkpoints) || []
        if (cps.length < 2) return 0
        return (scope.form.circuit && scope.s.recorder.canCircuit) ? scope.lapDistance() : scope.routeDistance(cps.length - 1)
      }
      // The route map and height graph, from the extension's trace in metres
      // (x east, y north): fitted, north up, to MAP_W x MAP_H on the route page,
      // or on the compass tab's drawer ('drawer') to the drawer's own size, as
      // measured (drawerSize), so a long or tall route uses the room there is;
      // and the heights as an area GRAPH_W x GRAPH_H. Worked out once per map
      // and size.
      var MAP_W = 280, MAP_H = 170, MAP_PAD = 14, GRAPH_W = 280, GRAPH_H = 64
      var CHEVRON_ROOM = 40   // px a sector needs on the map for its chevron (clear of both markers)
      scope.MAP_W = MAP_W; scope.MAP_H = MAP_H; scope.GRAPH_W = GRAPH_W; scope.GRAPH_H = GRAPH_H
      scope.drawerSize = { w: MAP_W, h: MAP_H }
      var mapCache = {}
      scope.mapView = function (kind) {
        var m = scope.s.route && scope.s.route.map
        if (!m || !m.pts || m.pts.length < 2) return null
        var size = kind === 'drawer' ? scope.drawerSize : { w: MAP_W, h: MAP_H }
        var W = size.w, H = size.h
        // lists from Lua: an empty one arrives as {}, not []
        function arr (v) { return Array.isArray(v) ? v : [] }
        var na = arr(scope.s.route.needsAlt)
        var key = scope.s.route.id + ':' + m.length + ':' + m.pts.length + ':' + !!m.straight + ':' + W + 'x' + H + ':' + na.join(',')
        var cached = mapCache[kind || 'page']
        if (cached && cached.key === key) return cached.view
        var all = m.pts.concat(arr(m.cps))
        var minx = Infinity, maxx = -Infinity, miny = Infinity, maxy = -Infinity
        all.forEach(function (p) {
          minx = Math.min(minx, p[0]); maxx = Math.max(maxx, p[0]); miny = Math.min(miny, p[1]); maxy = Math.max(maxy, p[1])
        })
        var sc = Math.min((W - 2 * MAP_PAD) / Math.max(maxx - minx, 1), (H - 2 * MAP_PAD) / Math.max(maxy - miny, 1))
        var ox = (W - (maxx - minx) * sc) / 2, oy = (H - (maxy - miny) * sc) / 2
        function P (p) { return [+(ox + (p[0] - minx) * sc).toFixed(1), +(oy + (maxy - p[1]) * sc).toFixed(1)] }
        var line = m.pts.map(function (p) { return P(p).join(',') }).join(' ')
        var circuit = scope.s.route.type === 'circuit'
        var cps = arr(m.cps).map(function (c, i) {
          var q = P(c)
          // noAlt: no altitude yet (warning red)
          return { x: q[0], y: q[1], n: i, finish: !circuit && i === m.cps.length - 1 && i > 0, noAlt: na.indexOf(i) >= 0 }
        })
        // a circuit's way round: a chevron midway along each sector (from a
        // checkpoint to the next, the last back to the start/finish), along the
        // stretch of line it's on; none where the sector's too short on the map
        // to fit one clear of the markers (CHEVRON_ROOM px)
        var arrows = []
        if (circuit) {
          var q = m.pts.map(P), at = [0]
          for (var i = 1; i < q.length; i++) at[i] = at[i - 1] + Math.hypot(q[i][0] - q[i - 1][0], q[i][1] - q[i - 1][1])
          var total = at[q.length - 1]
          // where along the line each checkpoint is: as the map recorded it
          // (cpFrac), or else its nearest point on the line
          var frac = arr(m.cpFrac)
          var along = [0]
          for (var c = 1; c < cps.length; c++) {
            if (frac.length === cps.length - 1) { along[c] = frac[c - 1] * total; continue }
            var best = 0, bestD = Infinity
            for (var v = 0; v < q.length; v++) {
              var dd = Math.hypot(q[v][0] - cps[c].x, q[v][1] - cps[c].y)
              if (dd < bestD) { bestD = dd; best = v }
            }
            along[c] = at[best]
          }
          along.push(total)
          for (var sct = 0; sct + 1 < along.length; sct++) {
            var from = along[sct], to = along[sct + 1]
            if (to - from < CHEVRON_ROOM) continue
            var mid = (from + to) / 2, k = 1
            while (k < q.length - 1 && at[k] < mid) k++
            var a = q[k - 1], b = q[k], t = at[k] > at[k - 1] ? (mid - at[k - 1]) / (at[k] - at[k - 1]) : 0
            arrows.push({ x: +(a[0] + t * (b[0] - a[0])).toFixed(1), y: +(a[1] + t * (b[1] - a[1])).toFixed(1),
                          deg: +(Math.atan2(b[1] - a[1], b[0] - a[0]) * 180 / Math.PI).toFixed(1), n: sct })
          }
        }
        // the height graph: an area under the smoothed heights, the lowest at the bottom
        var h = arr(m.heights), lo = m.minAlt || 0, span = Math.max((m.maxAlt || 0) - lo, 20)
        function Y (v) { return +(GRAPH_H - 4 - (v - lo) / span * (GRAPH_H - 14)).toFixed(1) }
        var area = 'M0 ' + GRAPH_H
        h.forEach(function (v, i) { area += ' L' + (i / Math.max(h.length - 1, 1) * GRAPH_W).toFixed(1) + ' ' + Y(v) })
        area += ' L' + GRAPH_W + ' ' + GRAPH_H + 'Z'
        var ticks = arr(m.cpFrac).map(function (f, i) { return { x: +(f * GRAPH_W).toFixed(1), n: i + 1 } })
        var view = { line: line, cps: cps, arrows: arrows, area: area, ticks: ticks, P: P, straight: !!m.straight,
                     scale: mapScale(sc), w: W, h: H }
        mapCache[kind || 'page'] = { key: key, view: view }
        return view
      }
      // the drawer's map area, in px (its SVG fills the drawer inside its
      // padding): measured when it opens, and every second after (the app's
      // box can be resized), so the map is drawn to fit it
      function measureDrawer () {
        var el = element[0].querySelector('.ett-map svg')
        if (!el) return
        var r = el.getBoundingClientRect()
        var w = Math.round(r.width), h = Math.round(r.height)
        if (w > 20 && h > 20 && (w !== scope.drawerSize.w || h !== scope.drawerSize.h)) {
          scope.$evalAsync(function () { scope.drawerSize = { w: w, h: h } })
        }
      }
      scope.$watch('s.mapOpen', function () { setTimeout(measureDrawer, 0) })
      var drawerTimer = setInterval(measureDrawer, 1000)
      scope.$on('$destroy', function () { clearInterval(drawerTimer) })
      // the car on the compass tab's course map: where, and which way it points
      // (worked out once per update from the extension, so the view watches one object)
      var carCache = { c: null, v: null, mark: null }
      var CAR_EDGE = 10   // px: the car's arrow is kept this far inside the map's edges
      scope.carMark = function () {
        var v = scope.mapView('drawer'), c = scope.s.route && scope.s.route.carOnMap
        if (!v || !c) return null
        if (carCache.c !== c || carCache.v !== v) {
          // off the map (way off course): held at its edge, CAR_EDGE in, so it
          // moves round the edge on the side the car is, still pointing its way
          var q = v.P([c.x, c.y])
          var x = Math.max(CAR_EDGE, Math.min(v.w - CAR_EDGE, q[0]))
          var y = Math.max(CAR_EDGE, Math.min(v.h - CAR_EDGE, q[1]))
          carCache = { c: c, v: v, mark: { x: x, y: y, deg: c.heading || 0, heading: c.heading !== undefined && c.heading !== null } }
        }
        return carCache.mark
      }
      // the compass tab opens and closes the course map (kept in the extension)
      scope.toggleMap = function () { call('setMapOpen', !scope.s.mapOpen) }
      // The map's scale bar: a round length (1, 2 or 5 of a power of ten) of
      // up to SCALE_MAX px, in m / km or ft / mi by the player's Length
      // setting. sc: px per m. { px, label }
      var SCALE_MAX = 64
      function niceBelow (v) {
        var p = Math.pow(10, Math.floor(Math.log10(v))), n = v / p
        return (n >= 5 ? 5 : n >= 2 ? 2 : 1) * p
      }
      function mapScale (sc) {
        var maxM = SCALE_MAX / sc
        if (isImperial()) {
          var mi = maxM / 1609.344
          if (mi >= 0.1) { var nm = niceBelow(mi); return { px: +(nm * 1609.344 * sc).toFixed(1), label: nm + ' mi' } }
          var ft = niceBelow(maxM / 0.3048)
          return { px: +(ft * 0.3048 * sc).toFixed(1), label: ft + ' ft' }
        }
        var m = niceBelow(maxM)
        return { px: +(m * sc).toFixed(1), label: m >= 1000 ? (m / 1000) + ' km' : m + ' m' }
      }
      function isImperial () {
        var units = window.UiUnits
        if (!units || !units.length) return false
        try { var conv = units.length(1000); return !!conv && (conv.unit === 'mi' || conv.unit === 'ft') } catch (e) { return false }
      }
      // a height, by the player's Length setting: m or ft, whole
      scope.fmtHeight = function (m) {
        if (m === undefined || m === null) return ''
        var imperial = false
        var units = window.UiUnits
        if (units && units.length) {
          try { var conv = units.length(1000); imperial = !!conv && (conv.unit === 'mi' || conv.unit === 'ft') } catch (e) { /* metric */ }
        }
        return imperial ? Math.round(m / 0.3048) + ' ft' : Math.round(m) + ' m'
      }
      scope.setWidth = function (i, w) { call('setCheckpointWidth', i + 1, Number(w)) }
      // Save is disabled with nothing to save: a new route with no
      // checkpoints and no name; a saved one as it was saved (its
      // checkpoints, name, circuit box and kind of checkpoint)
      scope.canSave = function () {
        var r = scope.s.recorder
        if (!r || !scope.form) return false
        var name = (scope.form.name || '').trim()
        var sv = r.saved
        if (!r.editing || !sv) return (r.checkpoints && r.checkpoints.length > 0) || name !== ''
        return !!sv.cpsChanged || name !== sv.name || !!scope.form.circuit !== !!sv.circuit ||
          (scope.form.cpType || 1) !== (r.savedCpType || 1)
      }
      // Saving an edit that changes the course (its checkpoints, circuit box
      // or kind of checkpoint: the extension's courseChanged) asks first: it
      // clears the route's times, map and barriers
      scope.save = function () {
        if (!scope.canSave()) return
        var go = function () { call('saveRoute', scope.form.name, !!scope.form.circuit, scope.form.cpType || 1) }
        var r = scope.s.recorder
        if (!(r && r.editing && r.saved && r.saved.courseChanged)) return go()
        scope.confirm({
          title: 'Course changed',
          text: 'Save the changed course?',
          detail: "Saving will clear this route's times, splits, history, route map and barriers.",
          okLabel: 'Save', danger: true,
          ok: go
        })
      }
      scope.load = function (r) { call('loadRoute', r.id) }
      // The route list's sort menu: a pill top right with the order and a
      // caret (up ascending, down descending). Clicking it lists the other
      // orders; clicking it again while open reverses the order. The
      // extension keeps the order and sorts the list (sortRoutes); the menu
      // being open is the app's alone. It closes on any other click in the
      // app, or after SORT_IDLE ms with the mouse away from it (never while
      // it's over the menu).
      var SORT_IDLE = 5000
      scope.SORTS = [
        { key: 'nearest', label: 'Nearest' }, { key: 'distance', label: 'Distance' },
        { key: 'lastDriven', label: 'Last Driven' }, { key: 'name', label: 'Name' },
        { key: 'type', label: 'Type' }
      ]
      scope.sortMenu = { open: false }
      var sortTimer = null
      function sortClose () {
        clearTimeout(sortTimer); sortTimer = null
        scope.sortMenu.open = false
      }
      // the mouse over the menu: no closing until it leaves
      var sortHover = false
      // (re)start the countdown to closing: on opening, and when the mouse leaves the menu
      scope.sortTouch = function () {
        clearTimeout(sortTimer); sortTimer = null
        if (sortHover) return
        sortTimer = setTimeout(function () { scope.$evalAsync(sortClose) }, SORT_IDLE)
      }
      scope.sortHover = function (on) {
        sortHover = on
        if (scope.sortMenu.open) scope.sortTouch()
      }
      scope.sortBy = function () {
        var by = (scope.s.routeSort && scope.s.routeSort.by) || 'nearest'
        for (var i = 0; i < scope.SORTS.length; i++) if (scope.SORTS[i].key === by) return scope.SORTS[i]
        return scope.SORTS[0]
      }
      scope.sortDesc = function () { return !!(scope.s.routeSort && scope.s.routeSort.desc) }
      scope.sortOthers = function () {
        var by = scope.sortBy().key
        return scope.SORTS.filter(function (o) { return o.key !== by })
      }
      scope.sortPill = function () {
        if (scope.sortMenu.open) {   // the same order again: reversed
          sortClose()
          call('sortRoutes', scope.sortBy().key)
        } else {
          scope.sortMenu.open = true
          scope.sortTouch()
        }
      }
      scope.sortPick = function (o) {
        sortClose()
        call('sortRoutes', o.key)
      }
      // any other click in the app closes it
      function sortOutside (e) {
        if (!scope.sortMenu.open || (e.target.closest && e.target.closest('.sort'))) return
        scope.$evalAsync(sortClose)
      }
      element[0].addEventListener('mousedown', sortOutside, true)
      scope.$on('$destroy', function () {
        clearTimeout(sortTimer)
        element[0].removeEventListener('mousedown', sortOutside, true)
      })
      scope.loadNearest = function () { call('loadNearestRoute') }
      scope.setRunExpanded = function (on) { call('setRunExpanded', !!on) }
      // Edit Route: the route's name and type come from the extension with it
      scope.editRoute = function (r) {
        scope.formSynced = false
        call('editRoute', r.id)
      }
      // Close: a finished run's back to the route's page; otherwise the route closes
      scope.close = function () {
        call(scope.s.run && scope.s.run.state === 'finished' ? 'closeResult' : 'closeRoute')
      }
      scope.navigate = function () { call('navigateToStart') }
      scope.teleport = function () { call('teleportToStart') }
      scope.start = function () { call('start') }
      scope.restart = function () { call('restart') }
      scope.abort = function () { call('abort') }
      scope.quickRestart = function () { call('quickRestart') }
      scope.stop = function () { call('stop') }
      // Settings dialog: open, change (kept in the extension as it changes, as
      // the route form is), save when something changed, close
      scope.openSettings = function () {
        scope.settingsSynced = false
        call('openSettings')
      }
      scope.settingChanged = function (key) { call('setSettingDraft', key, scope.settingsForm[key]) }
      // Default Checkpoint Width: typed in the player's units (m or ft), kept in m
      // its range in m, from the extension (settings.RANGES)
      function widthRange () {
        var r = scope.s.settings && scope.s.settings.ranges && scope.s.settings.ranges.checkpointWidth
        return r || [1, 1000]
      }
      scope.settingsWidth = { text: '', bad: false }
      function widthText (m) {
        if (typeof m !== 'number') return ''
        return String(Math.round((imperial() ? m / FT : m) * 10) / 10)
      }
      scope.widthRange = function () {
        var r = widthRange()
        return imperial() ? Math.ceil(r[0] / FT) + ' to ' + Math.floor(r[1] / FT) + ' ft'
                          : r[0] + ' to ' + r[1] + ' m'
      }
      scope.settingWidthChanged = function () {
        var t = (scope.settingsWidth.text || '').trim()
        var v = t === '' ? NaN : Number(t)
        if (!isNaN(v) && imperial()) v = v * FT
        v = Math.round(v * 10) / 10
        var r = widthRange()
        var ok = !isNaN(v) && v >= r[0] && v <= r[1]
        scope.settingsWidth.bad = !ok
        if (!ok) return
        scope.settingsForm.checkpointWidth = v
        scope.settingChanged('checkpointWidth')
      }
      // Barrier Distance: typed in the player's units (m or ft), kept in whole m
      // its range in m, from the extension (settings.RANGES)
      function distanceRange () {
        var r = scope.s.settings && scope.s.settings.ranges && scope.s.settings.ranges.barrierDistance
        return r || [300, 900]
      }
      scope.settingsDistance = { text: '', bad: false }
      function distanceText (m) {
        if (typeof m !== 'number') return ''
        return String(Math.round(imperial() ? m / FT : m))
      }
      scope.distanceRange = function () {
        var r = distanceRange()
        return imperial() ? Math.ceil(r[0] / FT) + ' to ' + Math.floor(r[1] / FT) + ' ft'
                          : r[0] + ' to ' + r[1] + ' m'
      }
      scope.settingDistanceChanged = function () {
        var t = (scope.settingsDistance.text || '').trim()
        var v = t === '' ? NaN : Number(t)
        if (!isNaN(v) && imperial()) v = v * FT
        v = Math.round(v)
        var r = distanceRange()
        var ok = !isNaN(v) && v >= r[0] && v <= r[1]
        scope.settingsDistance.bad = !ok
        if (!ok) return
        scope.settingsForm.barrierDistance = v
        scope.settingChanged('barrierDistance')
      }
      // Plan Barriers as Release (dev): a planner version, blank for none (0)
      scope.settingsPlanner = { text: '', bad: false }
      function plannerText (v) { return typeof v === 'number' && v >= 1 ? String(v) : '' }
      scope.settingPlannerChanged = function () {
        var t = (scope.settingsPlanner.text || '').trim()
        var v = t === '' ? 0 : Number(t)
        var ok = /^\d*$/.test(t) && v >= 0 && v <= 999
        scope.settingsPlanner.bad = !ok
        if (!ok) return
        scope.settingsForm.devBarrierPlanner = v
        scope.settingChanged('devBarrierPlanner')
      }
      scope.saveSettings = function () { call('saveSettings') }
      scope.closeSettings = function () { call('closeSettings') }
      scope.settingsDirty = function () {
        var saved = scope.s.settings && scope.s.settings.saved
        if (!saved) return false
        for (var k in saved) {
          if (Object.prototype.hasOwnProperty.call(saved, k) && scope.settingsForm[k] !== saved[k]) return true
        }
        return false
      }


      // Formatting
      // A time, short: no leading zeros but one before the point under a
      // second. units: whole units of 1/scale s (1000: ms, 10: tenths).
      // 70.343 -> 1:10.343, 65.3 -> 1:05.300, 1.233 -> 1.233, 0.999 -> 0.999.
      function shortTime (units, scale, decs, neg) {
        var perMinute = 60 * scale
        var m = Math.floor(units / perMinute)
        var ss = ((units % perMinute) / scale).toFixed(decs)
        if (m > 0 && ss.length < decs + 3) ss = '0' + ss   // 1:05.3, not 1:5.3
        return (neg ? '-' : '') + (m > 0 ? m + ':' : '') + ss
      }

      scope.fmtTime = function (t) {
        if (t === undefined || t === null) return '-.---'
        // round to whole milliseconds first, so 59.9996 shows as 1:00.000
        return shortTime(Math.round(Math.abs(t) * 1000), 1000, 3, t < 0)
      }
      scope.ceil = Math.ceil
      scope.round = Math.round

      // "Checkpoint 1 / 3" for sprints ("Split 1 / 3" once passed: done), "L1
      // Sector 1/3" for circuits
      scope.rowLabel = function (lap, n, total, done) {
        if (n === undefined || n === null) return ''
        return scope.s.route && scope.s.route.type === 'circuit'
          ? 'L' + lap + ' Sector ' + n + '/' + total
          : (done ? 'Split ' : 'Checkpoint ') + n + ' / ' + total
      }

      // The timing list shows ROWS_SHOWN rows (its height in app.html); a
      // shorter list is filled out with empty rows. used: rows already shown.
      var ROWS_SHOWN = 6
      var fillers = {}
      scope.fillerRows = function (used) {
        var n = Math.max(0, ROWS_SHOWN - used)
        if (!fillers[n]) fillers[n] = new Array(n)   // the same array while n stays put
        return fillers[n]
      }
      scope.isCircuit = function () { return !!(scope.s.route && scope.s.route.type === 'circuit') }

      // Hot lapping with the hideSectorTimes setting: the list shows laps only.
      scope.lapsOnly = function () { return scope.isCircuit() && !!scope.s.hideSectors }
      // Each completed lap's row (a lap's last sector row: its lapTime is the
      // lap's, its delta on the best earlier lap), with the reset penalties
      // of all that lap's sectors. Kept until the rows change: the same row
      // objects each digest, or ng-repeat would see new ones every time.
      var lapRowsFor = null, lapRowsLen = -1, lapRowsOut = []
      scope.lapRows = function () {
        var rows = (scope.s.run && scope.s.run.rows) || []
        if (rows === lapRowsFor && rows.length === lapRowsLen) return lapRowsOut
        var out = [], pen = 0
        for (var i = 0; i < rows.length; i++) {
          var r = rows[i]
          pen += r.penalty || 0
          if (r.n === r.total) {
            out.push({ lap: r.lap, n: r.n, total: r.total, lapTime: r.lapTime, delta: r.delta, penalty: pen })
            pen = 0
          }
        }
        lapRowsFor = rows; lapRowsLen = rows.length; lapRowsOut = out
        return out
      }

      // Finished sprint: the total against the previous best (none on a first
      // run). A record (purple) is a new best, including a first run.
      scope.totalDelta = function () {
        var run = scope.s.run
        if (!run || !run.result || !run.fastestRun || typeof run.fastestRun.total !== 'number') return null
        return run.result.total - run.fastestRun.total
      }
      scope.isRecord = function () { return !!(scope.s.run && scope.s.run.isPB) }

      // Hot lapping: a lap's last sector row carries the completed lap's time:
      // bold; the fastest lap so far this run green, or purple if it beats the
      // lap record as it stood when the run began (a first ever record too).
      scope.lapTimeClass = function (r) {
        if (!r || r.n !== r.total || typeof r.lapTime !== 'number') return ''
        var best = null
        var rows = (scope.s.run && scope.s.run.rows) || []
        for (var i = 0; i < rows.length; i++) {
          var x = rows[i]
          if (x.n === x.total && typeof x.lapTime === 'number' && (best === null || x.lapTime < best)) best = x.lapTime
        }
        if (r.lapTime !== best) return 'lapdone'
        var rec = scope.s.run.lapRecordAtStart
        return (typeof rec !== 'number' || best < rec) ? 'lapdone laprecord' : 'lapdone sessionbest'
      }

      // The passed rows, newest first (a copy; the state's list is oldest first).
      scope.newestFirst = function (rows) {
        return Array.isArray(rows) ? rows.slice().reverse() : []
      }

      // Stopped circuit: each lap against the lap before (none on lap 1), and
      // the run's best lap against the lap record when the run began, faster or
      // slower. The first lap record (first run, or a times file from before
      // lap records were kept) is a record with no delta.
      scope.lapDelta = function (i) {
        var laps = scope.s.run && scope.s.run.result && scope.s.run.result.lapTimes
        if (!laps || i < 1) return null
        return laps[i] - laps[i - 1]
      }
      scope.fastestLapDelta = function () {
        var run = scope.s.run
        if (!run || typeof run.fastestLap !== 'number' || !run.prevFastestLap ||
            typeof run.prevFastestLap.time !== 'number') return null
        return run.fastestLap - run.prevFastestLap.time
      }
      scope.isLapRecord = function () { return !!(scope.s.run && scope.s.run.isLapPB) }

      // keep the newest rows, at the top of the list, in view, unless the
      // player has scrolled down to look at earlier times
      scope.$watch(function () {
        var rows = scope.s.run && scope.s.run.rows
        return rows ? rows.length : 0
      }, function () {
        var el = element[0].querySelector('.ett-rows')
        var atTop = !el || el.scrollTop < 4
        var oldHeight = el ? el.scrollHeight : 0
        // after the new row is rendered: stay at the top, or keep the rows the
        // player scrolled to where they were (the new one went in above them)
        setTimeout(function () {
          var el2 = element[0].querySelector('.ett-rows')
          if (!el2) return
          if (atTop) el2.scrollTop = 0
          else el2.scrollTop += el2.scrollHeight - oldHeight
        }, 0)
      })
      // The big timer: tenths of a second, cut off (not rounded), so it reads
      // the same as the clock it follows: 59.99 shows as 59.9.
      scope.fmtTenths = function (t) {
        if (t === undefined || t === null) return '-.-'
        return shortTime(Math.floor(Math.abs(t) * 10 + 1e-6), 10, 1, t < 0)
      }

      // The big timer split into runs of digits and the separators and signs
      // between them (':', '.', '+', '-'), which are drawn as shapes
      // A delta for the big timer: to the millisecond, or over 99 s to the
      // hundredth, cut off (not rounded), so it still fits
      function timerDelta (d) {
        var a = Math.abs(d)
        if (a <= 99) return scope.fmtDelta(d)
        return (d < 0 ? '-' : '+') + (Math.floor(a * 100 + 1e-6) / 100).toFixed(2)
      }
      // The countdown over the screen: '3', '2', '1', then 'GO!' for a second
      // after the start, and 'PB!' for a moment at the finish of a sprint
      // that set a new best; nothing otherwise (or in the pause after Start)
      scope.countText = function () {
        var r = scope.s.run
        if (!r || scope.s.mode !== 'run') return ''
        if (r.state === 'staged') return (r.ready || !(r.countdown > 0)) ? '' : String(Math.ceil(r.countdown))
        if (r.state === 'running' && r.showGo) return 'GO!'
        if (r.state === 'finished' && r.showPB) return 'PB!'
        return ''
      }
      // what the big timer shows: the time, or for a moment after a checkpoint
      // its delta on the best (signed, to the millisecond)
      scope.timerParts = function () {
        // a reset's time penalty just added: +5.00 (red)
        var pen = scope.s.run && scope.s.run.flashPenalty
        if (typeof pen === 'number') return scope.timeParts(null, '+' + pen.toFixed(2))
        var d = scope.s.run && scope.s.run.flashDelta
        if (typeof d === 'number') return scope.timeParts(null, timerDelta(d))
        // the countdown: the clock hasn't started
        if (scope.s.run && scope.s.run.state === 'staged') return scope.timeParts(0)
        return scope.timeParts(scope.s.run && scope.s.run.time)
      }
      scope.timeParts = function (t, text) {
        var str = text !== undefined ? text : scope.fmtTenths(t)
        if (str === scope.lastTimeStr) return scope.lastTimeParts   // the same object while it's unchanged
        var parts = []
        str.split(/([:.+-])/).forEach(function (piece) {
          if (piece !== '') parts.push({ t: piece, sep: /^[:.+-]$/.test(piece) })
        })
        scope.lastTimeStr = str
        scope.lastTimeParts = parts
        return parts
      }
      scope.fmtDelta = function (d) {
        if (d === undefined || d === null) return ''
        return (d < 0 ? '-' : '+') + Math.abs(d).toFixed(3)
      }
      // Distances come from Lua in metres. Show them in the player's
      // Unit system -> Length setting via the game's global UiUnits, the way
      // the stock apps do: m/km for metric, ft/mi for imperial. Whole metres
      // or feet; km/mi to 1 decimal, or 2 under 1 (300 m is 0.19 mi).
      // the same, the number and its unit together (437m)
      scope.fmtDistTight = function (m) { return scope.fmtDist(m).replace(/\s+/g, '') }
      scope.fmtDist = function (m) {
        if (m === undefined || m === null) return ''
        var units = window.UiUnits
        if (units && units.length && units.buildString) {
          try {
            var conv = units.length(m)
            if (conv) {
              var decs = (conv.unit === 'km' || conv.unit === 'mi') ? (conv.val < 1 ? 2 : 1) : 0
              return units.buildString('length', m, decs)
            }
          } catch (e) { /* fall back to metric below */ }
        }
        return m < 1000 ? Math.round(m) + ' m' : (m / 1000).toFixed(1) + ' km'
      }
      // A longer distance, always in km or mi to 1 decimal, never m or ft,
      // with no space before the unit (0.1km at least, 12.4mi): the metric/imperial choice is the player's Length
      // setting, as for fmtDist
      scope.fmtLong = function (m) {
        if (m === undefined || m === null) return ''
        var imperial = false
        var units = window.UiUnits
        if (units && units.length) {
          try {
            var conv = units.length(m)
            imperial = !!conv && (conv.unit === 'mi' || conv.unit === 'ft')
          } catch (e) { /* metric */ }
        }
        // never 0.0 for a distance that isn't nothing: 60 m reads 0.1 km
        var v = m / (imperial ? 1609.344 : 1000)
        if (m > 0) v = Math.max(0.1, v)
        return v.toFixed(1) + (imperial ? 'mi' : 'km')
      }
      scope.cancelText = {
        reset: 'Vehicle reset',
        vehicle: 'Vehicle changed',
        teleport: 'Teleported',
        abort: 'Aborted',
        jump: 'Vehicle reset'
      }

      call('requestState')
    }
  }
}])
