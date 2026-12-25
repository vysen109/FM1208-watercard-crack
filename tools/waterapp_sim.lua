-- waterapp_sim.lua  --  模拟水卡 FM1208 waterapp 的只读 APDU 应答表
-- 基于 iceman 官方 client/luascripts/hf_14a_simapdu.lua 改写（作者 Iceman, v1.0.0）
-- 用途：Proxmark3 (02)｜模拟板（Proxmark3 Easy，需 iceman master 固件，含 FLAG_SIM_APDU）模拟卡，
--       把每个 I-block 的 APDU 交给本脚本，按终端交互顺序返回应答（占位示例，使用前请替换为自有环境数据）。
-- 用法：script run waterapp_sim [-h] [-t <type>] [-u <uid>] [-r <rnd16hex>]
--   -u  UID，默认 A1B2C3D4（示例值）
--   -r  GET CHALLENGE 返回的 8 字节挑战值（16 hex），默认 0000000000000000
--   -t  tag type，默认 4（ISO/IEC 14443-4）

local cmds = require('commands')
local getopt = require('getopt')
local ansicolors = require('ansicolors')

author = 'vysen109'
version = 'v0.1'
desc = [[
Simulates an FM1208/FMCOS waterapp CPU card by answering APDUs from a configurable
response table. Sample data below are placeholders - replace them with values
captured in your own authorized lab environment. Unknown APDUs are answered 9000.
Press <Enter> or the pm3 button to stop.
]]
usage = [[
script run waterapp_sim [-h] [-t <type>] [-u <hex>] [-r <hex16>]
]]
arguments = [[
    -h             this help
    -t <type>      hf 14a sim tag type that answers RATS, not 1 or 2 (default 4)
    -u <hex>       4, 7 or 10 byte UID (default A1B2C3D4, example only)
    -r <hex16>     challenge RND answered to GET CHALLENGE (8 bytes, default 0000000000000000)
]]

local FLAG_SIM_APDU = 0x2000
local FLAG_UID_IN_DATA = { [4] = 0x0010, [7] = 0x0020, [10] = 0x0030 }
local PART = 512

-- 协议固定的 FCI 应答（示例；实际以自己环境为准）
local FCI_PSE   = '6F15840E315041592E5359532E4444463031A5038801019000'
local FCI_WATER = '6F1084087761746572617070A5049F0801029000'
-- 0015 文件 READ BINARY 40 字节：占位示例（16 字节前缀 + 24 个 0），请替换为自己嗅探到的内容
local DATA_0015 = 'A0A1A2A3A4A5A6A7A8A9AAABACADAEAF' .. string.rep('00', 24)
-- 0017 记录 READ RECORD 01 BC 的 17 字节样本：虚构占位（余额 123.45 / 累计 50.00 / 2026-01-02 03:04:05 / 序号 7）
local RECORD_SAMPLE = '3930000088130000260102030405070040'

local rnd = '0000000000000000'

local function help()
    print(desc)
    print(usage)
    print(arguments)
end

local function answer(apdu)
    local h = apdu:upper()
    if h:sub(1, 12) == '00A40000023F' then
        -- SELECT MF 3F00 / 3F01
        if h == '00A40000023F00' then return FCI_PSE end
        if h == '00A40000023F01' then return FCI_WATER end
        return '6A82'
    end
    if h:sub(1, 10) == '00A4000002' then
        -- SELECT by FID: 0015 / 0017 / others
        return '9000'
    end
    if h == '0084000008' then
        return rnd .. '9000'
    end
    if h:sub(1, 4) == '0082' then
        -- EXTERNAL AUTHENTICATE: 记录密文（CE）
        print('!! EXTERNAL_AUTH ' .. h .. '  (CE=' .. h:sub(11, 26) .. ')')
        return '9000'
    end
    if h:sub(1, 10) == '00B0950000' then
        return DATA_0015 .. '9000'
    end
    if h:sub(1, 10) == '00B201BC00' then
        return RECORD_SAMPLE .. '9000'
    end
    if h:sub(1, 4) == '00DC' then
        print('!! UPDATE_RECORD ' .. h)
        return '9000'
    end
    return '9000'
end

local function send_answer(ans)
    while #ans > PART * 2 do
        core.SendCommandNG(cmds.CMD_HF_ISO14443A_SIM_APDU_PART, ans:sub(1, PART * 2))
        ans = ans:sub(PART * 2 + 1)
    end
    core.SendCommandNG(cmds.CMD_HF_ISO14443A_SIM_APDU, ans)
end

local function main(args)
    local tagtype = 4
    local uid = 'A1B2C3D4'
    for o, a in getopt.getopt(args, 'ht:u:r:') do
        if o == 'h' then return help() end
        if o == 't' then tagtype = tonumber(a) end
        if o == 'u' then uid = a end
        if o == 'r' then rnd = a:upper() end
    end

    if tagtype == nil or tagtype < 1 or tagtype > 15 then
        print('tag type must be 1..15'); return
    end
    if #rnd ~= 16 or rnd:match('^%x+$') == nil then
        print('rnd must be 16 hex chars'); return
    end
    local uidflag = FLAG_UID_IN_DATA[#uid // 2]
    if #uid % 2 ~= 0 or uidflag == nil or uid:match('^%x+$') == nil then
        print('UID must be 4, 7 or 10 hex bytes'); return
    end

    local flags = FLAG_SIM_APDU + uidflag
    local payload = string.format('%02X%02X%02X', tagtype, flags % 256, flags // 256)
                    ..uid..string.rep('00', 10 - #uid // 2)
                    ..string.rep('00', 1 + 20 + 2 + 32 + 1)

    print('WATERAPP_SIM ready uid='..uid..' rnd='..rnd)
    print('Press <Enter> or the pm3 button to stop')
    core.SendCommandNG(cmds.CMD_HF_ISO14443A_SIMULATE, payload)

    while true do
        if core.kbd_enter_pressed() then
            core.SendCommandNG(cmds.CMD_BREAK_LOOP, '')
            core.WaitForResponseTimeout(cmds.CMD_HF_MIFARE_SIMULATE, 1000)
            break
        end

        local resp = core.WaitForResponseTimeout(cmds.CMD_UNKNOWN, 100)
        if resp then
            local count, cmd, length, magic, status = bin.unpack('SSIc', resp)
            if cmd == cmds.CMD_HF_MIFARE_SIMULATE then
                print(string.format('Simulation ended, status %d', status))
                break
            end

            if cmd == cmds.CMD_HF_ISO14443A_SIM_APDU then
                local _, apdu = bin.unpack('H'..length, resp, 13)
                local ans = answer(apdu)
                print('>> ' .. apdu .. '   << ' .. ans)
                send_answer(ans)
            end
        end
    end
end

main(args)
