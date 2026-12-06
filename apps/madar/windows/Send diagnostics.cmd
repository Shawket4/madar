@echo off
rem Madar Cashier: open the diagnostic screen instead of the till, for a till
rem that will not start. It makes a locked copy of the till's data to send to
rem Madar support or save to a file.
start "" "%~dp0madar.exe" --madar-diagnostics
