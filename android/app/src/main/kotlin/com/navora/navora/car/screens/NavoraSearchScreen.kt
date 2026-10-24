package com.navora.navora.car.screens

import androidx.car.app.CarContext
import androidx.car.app.Screen
import androidx.car.app.model.Action
import androidx.car.app.model.ItemList
import androidx.car.app.model.Row
import androidx.car.app.model.SearchTemplate
import androidx.car.app.model.Template
import com.navora.navora.car.CarBridge
import com.navora.navora.car.CarNavState
import com.navora.navora.car.invalidateOnCarStateChanges

/**
 * Destination search. While driving the host may restrict the keyboard;
 * results are capped and every tap posts a command for Dart to resolve
 * via Photon/OSRM on the phone.
 *
 * W0-2: real results. Dart resolves the submitted query with Photon and
 * pushes car-safe rows back over `updateSearchResults`; tapping a row posts
 * `selectSearchResult` with its index and Dart starts guidance. Empty and
 * offline states are honest (message + explicit Retry row, never a throw).
 */
class NavoraSearchScreen(carContext: CarContext) : Screen(carContext) {
  @Volatile private var submitted: String = ""

  init {
    // Live rows: Dart pushes results asynchronously over the bridge.
    invalidateOnCarStateChanges()
  }

  private val callback = object : SearchTemplate.SearchCallback {
    override fun onSearchTextChanged(searchText: String) {
      invalidate()
    }

    override fun onSearchSubmitted(searchText: String) {
      val query = searchText.take(80).trim()
      if (query.isEmpty()) return
      submitted = query
      // Phone resolves Photon; show an explicit in-flight row meanwhile.
      CarNavState.beginSearch(query)
      CarNavState.postCarCommand(CarBridge.CMD_SEARCH, query)
      invalidate()
    }
  }

  private fun retrySearch() {
    if (submitted.isEmpty()) return
    CarNavState.beginSearch(submitted)
    CarNavState.postCarCommand(CarBridge.CMD_SEARCH, submitted)
    invalidate()
  }

  override fun onGetTemplate(): Template {
    val list = ItemList.Builder()
    when {
      submitted.isEmpty() -> {
        list.setNoItemsMessage("Type a place, then Search")
      }
      !CarNavState.searchCompleted -> {
        list.addItem(
          Row.Builder()
            .setTitle("Searching on the phone…")
            .addText("Navora resolves this with Photon on your phone")
            .build(),
        )
      }
      CarNavState.searchResults.isEmpty() -> {
        list.setNoItemsMessage(
          if (CarNavState.searchFailed) {
            "Couldn't search — check the phone connection"
          } else {
            "No places found for \"" + submitted.take(40) + "\""
          },
        )
        list.addItem(
          Row.Builder()
            .setTitle("Retry search")
            .addText("Try \"" + submitted.take(40) + "\" again")
            .setOnClickListener { retrySearch() }
            .build(),
        )
      }
      else -> {
        CarNavState.searchResults.forEachIndexed { index, result ->
          list.addItem(
            Row.Builder()
              .setTitle(result.title)
              .addText(result.subtitle.ifBlank { "Tap to navigate" })
              .setOnClickListener {
                CarNavState.postCarCommand(
                  CarBridge.CMD_SELECT_SEARCH_RESULT,
                  index.toString(),
                )
              }
              .build(),
          )
        }
      }
    }
    return SearchTemplate.Builder(callback)
      .setSearchHint("Search places")
      .setHeaderAction(Action.BACK)
      .setItemList(list.build())
      .setShowKeyboardByDefault(false)
      .build()
  }
}
