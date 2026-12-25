----------------------------------------------------------------------------------
-- Module Name: VIC_Sound - RTL
-- Target Devices: XC7A35T
--
-- Description:
--   Sound generator of the VIC chip (MOS 6560 / 6561) of the VIC-20.
--   Model taken from the VICE emulator (vic20sound.c), consistent with the
--   constants of the Commodore documentation (3995 / 7990 / 15980 Hz NTSC).
--
--   Registers (held by the VDU module, which sends them here):
--     $900A : voice 1 (bass)      bit 7 = on, bits 6-0 = X
--     $900B : voice 2 (alto)      bit 7 = on, bits 6-0 = X
--     $900C : voice 3 (soprano)   bit 7 = on, bits 6-0 = X
--     $900D : noise               bit 7 = on, bits 6-0 = X
--     $900E : bits 3-0 = main volume (0..15)
--
--   How a voice works:
--     - divider a = 127 - X  (special case: X = 127 --> a = 128)
--     - one step every a x N phi2 cycles, with N = 16 / 8 / 4 / 2 for
--       voice 1 / voice 2 / voice 3 / noise
--     - one step = shift of an 8-bit register which receives NOT(bit 7):
--       the output (bit 0) is a 50% square wave, 16 steps long
--     ==> F voice 1 = phi2 / (256 x a)
--         F voice 2 = phi2 / (128 x a)
--         F voice 3 = phi2 / ( 64 x a)
--     - when the voice is off, the register receives 0 and its output goes to 0
--   Noise:
--     - 16-bit LFSR, new bit = b3 xor b12 xor b14 xor b15 (forced to 1 when
--       the voice is off), it moves every a x 2 phi2 cycles
--     - the 8-bit output register only moves on a rising edge of bit 0 of
--       the LFSR
--   Mixing:
--     - Level = (sum of the 4 outputs, 0..4) x volume (0..15) = 0..60
--   Buzzer output (same chain as HectorSound):
--     - Level x 512 (computed as x 2^16, output >> 7), then a first order
--       high-pass filter at each Phi2_En:
--       y = (y + x - x_prev) x (1 - 2^-13), cut-off frequency about 20 Hz.
--       It removes the DC component, so that the buzzer is not biased when
--       the sound is off
--     - 16-bit unsigned sample centered on x"8000"
--     - first order sigma-delta on 16 bits, at the frequency of Clk
--
--   Clock:
--     Everything runs on Clk. Phi2_En is an enable, '1' during ONE Clk period
--     per CPU cycle: it is P01 of the VDU module. The pitch of the voices
--     follows its frequency.
--
--   Tone output:
--     Pulse train for the passive buzzer (JA1, pin J1 in the xdc), same as the
--     Tone output of the Hector projects.
--
-- Dependencies: none
----------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity VIC_Sound is
  port ( Clk      : in  std_logic;                     -- system clock (50 MHz)
         Rst      : in  std_logic;                     -- synchronous reset, active high
         Phi2_En  : in  std_logic;                     -- one pulse per CPU cycle
         Reg_900A : in  std_logic_vector(7 downto 0);  -- voice 1 (bass)
         Reg_900B : in  std_logic_vector(7 downto 0);  -- voice 2 (alto)
         Reg_900C : in  std_logic_vector(7 downto 0);  -- voice 3 (soprano)
         Reg_900D : in  std_logic_vector(7 downto 0);  -- noise
         Reg_900E : in  std_logic_vector(7 downto 0);  -- bits 3-0: volume
         Level    : out std_logic_vector(5 downto 0);  -- digital level 0..60 (simulation)
         Sample   : out signed(15 downto 0);           -- filtered sample (simulation)
         Tone     : out std_logic                      -- buzzer output (sigma-delta)
       );
end VIC_Sound;

architecture RTL of VIC_Sound is

type reg_array   is array (0 to 3) of std_logic_vector(7 downto 0);
type count_array is array (0 to 3) of unsigned(7 downto 0);

signal Regs    : reg_array;                                  -- sound registers, 0..2 = voices, 3 = noise
signal Cnt     : count_array := (others => (others => '0')); -- divider of each voice, counts down from a - 1
signal Shift   : reg_array   := (others => (others => '0')); -- shift register of each voice, bit 0 = output
signal LFSR    : std_logic_vector(15 downto 0) := (others => '0'); -- pseudo-random generator of the noise
signal Presc   : unsigned(3 downto 0) := (others => '0');    -- common prescaler, counts the phi2 cycles
signal Tick    : std_logic_vector(3 downto 0);               -- prescaled enable of each voice
signal Level_r : unsigned(5 downto 0) := (others => '0');    -- mixed level, 0..60
signal Xprev   : signed(31 downto 0) := (others => '0');     -- high-pass filter: previous input
signal Hpf     : signed(31 downto 0) := (others => '0');     -- high-pass filter: output
signal Smp     : unsigned(15 downto 0) := x"8000";           -- sample sent to the sigma-delta, x"8000" = silence
signal Acc     : unsigned(16 downto 0) := (others => '0');   -- sigma-delta accumulator, bit 16 = carry = Tone

-- Reload value of the divider: a - 1, with a = 127 - X (128 if X = 127)
function Reload(r : std_logic_vector(7 downto 0)) return unsigned is
  variable a : unsigned(7 downto 0);
begin
  a := '0' & unsigned(not r(6 downto 0));        -- 127 - X
  if(a = 0) then
    a := to_unsigned(128, 8);
  end if;
  return a - 1;
end function;

begin

Regs(0) <= Reg_900A;
Regs(1) <= Reg_900B;
Regs(2) <= Reg_900C;
Regs(3) <= Reg_900D;

--------------------------------------------------------------------------
-- Common prescaler: one tick every 16 / 8 / 4 / 2 phi2 cycles           --
--------------------------------------------------------------------------
Tick(0) <= Phi2_En when(Presc = "1111")             else '0';  -- voice 1: /16
Tick(1) <= Phi2_En when(Presc(2 downto 0) = "111")  else '0';  -- voice 2: /8
Tick(2) <= Phi2_En when(Presc(1 downto 0) = "11")   else '0';  -- voice 3: /4
Tick(3) <= Phi2_En when(Presc(0) = '1')             else '0';  -- noise  : /2

--------------------------------------------------------------------------
-- Oscillators                                                          --
--------------------------------------------------------------------------
process(Clk)
variable fb     : std_logic;
variable newbit : std_logic;
begin
  if rising_edge(Clk) then
    if(Rst = '1') then
      Presc <= (others => '0');
      Cnt   <= (others => (others => '0'));
      Shift <= (others => (others => '0'));
      LFSR  <= (others => '0');

    elsif(Phi2_En = '1') then
      Presc <= Presc + 1;

      for v in 0 to 3 loop
        if(Tick(v) = '1') then
          if(Cnt(v) = 0) then
            Cnt(v) <= Reload(Regs(v));

            -- Square voices: one shift each time the divider ends
            if(v < 3) then
              Shift(v) <= Shift(v)(6 downto 0) & ((not Shift(v)(7)) and Regs(v)(7));

            -- Noise: the LFSR moves, the output moves on a rising edge of bit 0
            else
              fb     := LFSR(3) xor LFSR(12) xor LFSR(14) xor LFSR(15);
              newbit := fb or (not Regs(3)(7));          -- forced to 1 when off
              LFSR   <= LFSR(14 downto 0) & newbit;
              if(newbit = '1' and LFSR(0) = '0') then
                Shift(3) <= Shift(3)(6 downto 0) & ((not Shift(3)(7)) and Regs(3)(7));
              end if;
            end if;

          else
            Cnt(v) <= Cnt(v) - 1;
          end if;
        end if;
      end loop;
    end if;
  end if;
end process;

--------------------------------------------------------------------------
-- Mixing and volume                                                    --
--------------------------------------------------------------------------
process(Clk)
variable Sum : unsigned(2 downto 0);
begin
  if rising_edge(Clk) then
    if(Rst = '1') then
      Level_r <= (others => '0');
    else
      Sum := ("00" & Shift(0)(0)) + ("00" & Shift(1)(0)) + ("00" & Shift(2)(0))
           + ("00" & (Shift(3)(0) and Regs(3)(7)));
      Level_r <= resize(Sum * unsigned(Reg_900E(3 downto 0)), 6);   -- 0..60
    end if;
  end if;
end process;

--------------------------------------------------------------------------
-- Buzzer output: high-pass filter, 16-bit sample, sigma-delta          --
--------------------------------------------------------------------------
process(Clk)
variable x, d, s : signed(31 downto 0);
begin
  if rising_edge(Clk) then
    if(Rst = '1') then
      Xprev <= (others => '0');
      Hpf   <= (others => '0');
      Smp   <= x"8000";
      Acc   <= (others => '0');
    else
      if(Phi2_En = '1') then
        -- Level x 2^16: 7 fraction bits, so that the high-pass filter decays
        -- down to zero (like the microvolts of HectorSound)
        x := shift_left(resize(signed('0' & Level_r), 32), 16);
        -- First order high-pass filter: y = (y + x - x_prev) x (1 - 2^-13)
        d := Hpf + x - Xprev;
        Hpf   <= d - shift_right(d, 13);
        Xprev <= x;
        -- 16-bit unsigned sample, centered on x"8000", saturated
        s := shift_right(d, 7) + 32768;                       -- 1 step of Level = 512
        if(s > 65535) then
          Smp <= x"FFFF";
        elsif(s < 0) then
          Smp <= x"0000";
        else
          Smp <= unsigned(s(15 downto 0));
        end if;
      end if;
      -- First order sigma-delta at the frequency of Clk
      Acc <= ('0' & Acc(15 downto 0)) + ('0' & Smp);
    end if;
  end if;
end process;

Level  <= std_logic_vector(Level_r);
Sample <= signed(Smp xor x"8000");
Tone   <= Acc(16);

end RTL;
