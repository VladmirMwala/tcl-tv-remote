@echo off
rem Mirrors and controls the TV in a window with scrcpy (same as "tv mirror").
rem Options:  "Mirror TV.bat" off      TV panel off while mirroring
rem           "Mirror TV.bat" record   also record the mirror to the captures folder
call "%~dp0tv.cmd" mirror %*
