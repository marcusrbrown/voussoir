// Marks the page the button was pressed for.
chrome.tabs.query({ active: true, currentWindow: true }, ([tab]) => {
  chrome.scripting.executeScript({ target: { tabId: tab.id }, func: () => { document.documentElement.dataset.popup = "opened"; } });
});
