`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:         Skykraft
// Engineer:        Dino Colling
//
// Create Date:     16.12.2025 14:57:42
// Module Name:     LORA_tx
// Project Name:    Turtle GPS
// Description:     Transmission control module for the SX1276.
//
//                  Works like an Arduino LoRa library: it reads registers back over MISO
//                  and only moves on once the chip is in the state it expects.
//
//                  Sequence per packet (started by tx_start, same handshake as before):
//                    1. Load the 64-byte packet from the data handler (unchanged)
//                    2. Read RegOpMode until it reads 0x89 (LoRa standby); write 0x89 if not
//                    3. Per register: read, compare, write only if different, read back
//                       (preamble, hop period, DIO mapping, payload length, FIFO base, FIFO pointer);
//                       the IRQ flags are cleared with a plain write
//                    4. Write the 64 packet bytes to the FIFO
//                    5. Read RegOpMode again (expect 0x89), then write 0x8B (TX)
//                    6. Poll RegOpMode until it reads 0x8B (the chip steps 0x89 -> 0x8A -> 0x8B).
//                       If it never gets there: force standby, wait, and retry (MAX_TX_RETRY)
//                    7. Wait for TxDone (polling RegIrqFlags, or the DIO0 pin)
//                    8. Check the chip is back in standby, clear the IRQ flags, raise tx_done
//
//                  tx_done now means "packet finished (or gave up)", not "SPI sequence finished".
//
//                  Assumptions: SCLK is SPI_Tick gated by SCLK_en (rising edge samples), CSN /
//                  SDATA / SCLK_en idle at 1 / 0 / 1 when this module is not using the bus, and
//                  MISO is the SX1276 MISO pin.
//
// Revision:
// Revision 1.02 - Rewritten with read-back and verification
//////////////////////////////////////////////////////////////////////////////////

module LORA_tx #(
        // Kept only so instantiations that still override them compile (not used)
        parameter           delay               = 50,
        parameter           tx_mode_delay       = 14'd50,

        parameter           frame_gap           = 4,        // SPI_Tick periods CSN stays high between frames
        parameter           stby_settle         = 400,      // ticks to wait after writing standby (400 x 1 us = 0.4 ms)
        parameter           pre_tx_delay        = 0,        // ticks between the FIFO write and the pre-TX standby check
        parameter           MAX_STBY_TRIES      = 5,        // standby writes before giving up on a packet
        parameter           MAX_VERIFY_TRIES    = 5,        // write/read-back attempts per register
        parameter           MODE_POLL_MAX       = 40,       // RegOpMode reads allowed while waiting for TX (about 10 ms)
        parameter           MAX_TX_RETRY        = 3,        // TX restarts after a failed start or a TxDone timeout
        parameter           TXDONE_FROM_DIO0    = 1,        // 1 = wait on the DIO0 pin, 0 = poll RegIrqFlags over SPI
        parameter           irq_poll_gap        = 250,      // ticks between RegIrqFlags reads when polling (1 ms)
        //parameter           TX_TIMEOUT_TICKS    = 100000    // 100 ms (airtime is about 70 ms) - SF8
        //parameter           TX_TIMEOUT_TICKS    = 200000    // 200 ms (airtime is about 153 ms) - SF9
        //parameter           TX_TIMEOUT_TICKS    = 400000    // 400 ms (airtime is about 277 ms) - SF10
        //parameter           TX_TIMEOUT_TICKS    = 700000    // 700 ms (airtime is about 525 ms) - SF11
        parameter           TX_TIMEOUT_TICKS    = 1200000    // 1200 ms (airtime is about 933 ms) - SF12
    )(
        input wire          clk,
        input wire          SPI_Tick,
        input wire          tx_start,
        input wire [7:0]    packet_byte,
        input wire          MISO,                           // NEW: SX1276 MISO
        input wire          DIO0,                           // NEW: SX1276 DIO0 (TxDone), only used if TXDONE_FROM_DIO0 = 1
        output wire         tx_initialised,
        output wire         CSN,
        output wire         SDATA,
        output wire         SCLK_en_tx,
        output wire         tx_done,
        output wire [7:0]   dbg_opmode,                     // last RegOpMode value read
        output wire [7:0]   dbg_irq,                        // last RegIrqFlags value seen
        output wire [7:0]   dbg_fail_count,                 // failed TX starts / timeouts since power-up (saturates at 255)
        output wire         dbg_tx_fail,                    // 1 = the last packet was abandoned
        output wire         dbg_cfg_fail,                   // sticky: a register would not hold its value
        output wire [5:0]   dbg_state
    );


    //--------------------------------------------------------------------------------------------------
    //  States
    //--------------------------------------------------------------------------------------------------

    localparam [5:0]    ST_IDLE         = 6'd0,
                        ST_STBY_RD      = 6'd1,     //Issue read of RegOpMode
                        ST_STBY_RD_W    = 6'd2,     //Wait for it and check for 0x89
                        ST_STBY_WR      = 6'd3,     //Issue write of 0x89
                        ST_STBY_WR_W    = 6'd4,
                        ST_STBY_SETTLE  = 6'd5,
                        ST_CFG_RD       = 6'd6,     //Issue read (or plain write) of a configuration register
                        ST_CFG_RD_W     = 6'd7,
                        ST_CFG_WR_W     = 6'd8,
                        ST_FIFO         = 6'd9,
                        ST_FIFO_W       = 6'd10,
                        ST_PRETX        = 6'd11,
                        ST_TX_WR        = 6'd12,    //Write 0x8B
                        ST_TX_WR_W      = 6'd13,
                        ST_TX_POLL      = 6'd14,    //Read RegOpMode until it shows TX
                        ST_TX_POLL_W    = 6'd15,
                        ST_WAIT_DONE    = 6'd16,
                        ST_IRQ_W        = 6'd17,
                        ST_FIN_OP       = 6'd18,    //Check the chip returned to standby
                        ST_FIN_OP_W     = 6'd19,
                        ST_FIN_CLR      = 6'd20,    //Clear IRQ flags
                        ST_FIN_CLR_W    = 6'd21,
                        ST_FAIL         = 6'd22,    //TX did not start or never finished
                        ST_FAIL_W       = 6'd23,
                        ST_FAIL_SETTLE  = 6'd24,
                        ST_FINISH       = 6'd25;

    localparam [1:0]    E_IDLE          = 2'd0,
                        E_RUN           = 2'd1,
                        E_END           = 2'd2,
                        E_GAP           = 2'd3;

    localparam [2:0]    CFG_LAST        = 3'd7;


    //--------------------------------------------------------------------------------------------------
    //  Registers
    //--------------------------------------------------------------------------------------------------

    //Tick edge detection and input synchronisers
    reg         SPI_Tick_d          = 1'b0;
    reg         miso_m              = 1'b0, miso_s = 1'b0;
    reg         dio0_m              = 1'b0, dio0_s = 1'b0;

    wire        tick_fall           = SPI_Tick_d & ~SPI_Tick;
    wire        tick_rise           = ~SPI_Tick_d & SPI_Tick;

    //Outputs
    reg         CSN_reg             = 1'b1;
    reg         SDATA_reg           = 1'b0;
    reg         SCLK_en             = 1'b1;
    reg         tx_done_reg         = 1'b1;
    reg         tx_initialised_reg  = 1'b1;
    reg [7:0]   dbg_opmode_r        = 8'h00;
    reg [7:0]   dbg_irq_r           = 8'h00;
    reg [7:0]   fail_count          = 8'h00;
    reg         tx_fail_r           = 1'b0;
    reg         cfg_fail_r          = 1'b0;

    //Packet
    reg [511:0] packet_reg          = 512'd0;
    reg [7:0]   ld_idx              = 8'd0;

    //SPI frame engine
    reg [1:0]   es                  = E_IDLE;
    reg         rq_go               = 1'b0;
    reg [7:0]   rq_cmd              = 8'h00;
    reg [7:0]   rq_data             = 8'h00;
    reg         rq_fifo             = 1'b0;
    reg [7:0]   cur_byte            = 8'h00;
    reg [2:0]   bitidx              = 3'd0;
    reg [6:0]   byteidx             = 7'd0;
    reg [6:0]   nbytes              = 7'd0;
    reg [7:0]   miso_shift          = 8'h00;
    reg [7:0]   rx_byte             = 8'h00;
    reg         smp_pend            = 1'b0;
    reg         eng_done            = 1'b0;
    reg [7:0]   gap_cnt             = 8'd0;

    //Sequencer
    reg [5:0]   st                  = ST_IDLE;
    reg [5:0]   after_stby          = ST_CFG_RD;
    reg [2:0]   cfg_idx             = 3'd0;
    reg [3:0]   vtries              = 4'd0;
    reg [3:0]   tries               = 4'd0;
    reg [6:0]   poll_cnt            = 7'd0;
    reg [2:0]   retry               = 3'd0;
    reg [23:0]  tmr                 = 24'd0;
    reg [23:0]  tmo                 = 24'd0;

    //Registers written before every packet: {address, value, write-only flag}
    reg [6:0]   cfg_addr    [0:7];
    reg [7:0]   cfg_data    [0:7];
    reg         cfg_kind    [0:7];  //1 = plain write (no read-back)

    initial
    begin
        cfg_addr[0] = 7'h20;    cfg_data[0] = 8'h00;    cfg_kind[0] = 1'b0;     //RegPreambleMsb
        cfg_addr[1] = 7'h21;    cfg_data[1] = 8'h20;    cfg_kind[1] = 1'b0;     //RegPreambleLsb (32 symbols)
        cfg_addr[2] = 7'h24;    cfg_data[2] = 8'h00;    cfg_kind[2] = 1'b0;     //RegHopPeriod
        cfg_addr[3] = 7'h40;    cfg_data[3] = 8'h40;    cfg_kind[3] = 1'b0;     //RegDioMapping1 (DIO0 = TxDone)
        cfg_addr[4] = 7'h12;    cfg_data[4] = 8'hFF;    cfg_kind[4] = 1'b1;     //RegIrqFlags: clear all
        cfg_addr[5] = 7'h22;    cfg_data[5] = 8'h40;    cfg_kind[5] = 1'b0;     //RegPayloadLength (64 bytes)
        cfg_addr[6] = 7'h0E;    cfg_data[6] = 8'h00;    cfg_kind[6] = 1'b0;     //RegFifoTxBaseAddr
        cfg_addr[7] = 7'h0D;    cfg_data[7] = 8'h00;    cfg_kind[7] = 1'b0;     //RegFifoAddrPtr
    end


    //--------------------------------------------------------------------------------------------------
    //  Helper tasks (non-blocking, used inside the clocked block)
    //--------------------------------------------------------------------------------------------------

    task issue_read;
        input [6:0] a;
        begin
            rq_cmd  <= {1'b0, a};
            rq_data <= 8'h00;
            rq_fifo <= 1'b0;
            rq_go   <= 1'b1;
        end
    endtask

    task issue_write;
        input [6:0] a;
        input [7:0] d;
        begin
            rq_cmd  <= {1'b1, a};
            rq_data <= d;
            rq_fifo <= 1'b0;
            rq_go   <= 1'b1;
        end
    endtask

    task issue_fifo;
        begin
            rq_cmd  <= 8'h80;           //Write, address 0x00 (FIFO), burst
            rq_data <= 8'h00;
            rq_fifo <= 1'b1;
            rq_go   <= 1'b1;
        end
    endtask

    task cfg_advance;
        begin
            vtries <= 4'd0;
            if (cfg_idx == CFG_LAST)
            begin
                st <= ST_FIFO;
            end
            else
            begin
                cfg_idx <= cfg_idx + 3'd1;
                st      <= ST_CFG_RD;
            end
        end
    endtask


    //--------------------------------------------------------------------------------------------------
    //  Main clocked block
    //--------------------------------------------------------------------------------------------------

    always @(posedge clk)
    begin
        SPI_Tick_d  <= SPI_Tick;
        miso_m      <= MISO;
        miso_s      <= miso_m;
        dio0_m      <= DIO0;
        dio0_s      <= dio0_m;

        //MISO is sampled on the rising edge of SCLK (SPI_Tick), in the middle of the bit
        if (tick_rise && smp_pend)
        begin
            miso_shift  <= {miso_shift[6:0], miso_s};
            smp_pend    <= 1'b0;
        end

        //Everything else advances on the falling edge of SPI_Tick (where MOSI changes)
        if (tick_fall)
        begin
            eng_done <= 1'b0;

            //----------------------------------------------------------------------------------
            //  SPI frame engine: runs one frame at a time when rq_go is set
            //----------------------------------------------------------------------------------
            case (es)
                E_IDLE:
                begin
                    CSN_reg     <= 1'b1;
                    SCLK_en     <= 1'b1;
                    SDATA_reg   <= 1'b0;
                    if (rq_go)
                    begin
                        rq_go       <= 1'b0;
                        cur_byte    <= rq_cmd;
                        byteidx     <= 7'd0;
                        bitidx      <= 3'd1;
                        nbytes      <= rq_fifo ? 7'd65 : 7'd2;
                        CSN_reg     <= 1'b0;                    //CSN low, clock on and first bit together
                        SCLK_en     <= 1'b0;
                        SDATA_reg   <= rq_cmd[7];
                        smp_pend    <= 1'b0;
                        es          <= E_RUN;
                    end
                end

                E_RUN:
                begin
                    SDATA_reg   <= cur_byte[3'd7 - bitidx];
                    smp_pend    <= (byteidx == 7'd1) && !rq_fifo;   //Second byte: capture MISO (read data, or old value on a write)
                    if (bitidx == 3'd7)
                    begin
                        if (byteidx == nbytes - 7'd1)
                        begin
                            es          <= E_END;
                        end
                        else
                        begin
                            byteidx     <= byteidx + 7'd1;
                            bitidx      <= 3'd0;
                            if (rq_fifo)
                            begin
                                cur_byte    <= packet_reg[511:504];
                                packet_reg  <= {packet_reg[503:0], 8'h00};
                            end
                            else
                            begin
                                cur_byte    <= rq_data;
                            end
                        end
                    end
                    else
                    begin
                        bitidx <= bitidx + 3'd1;
                    end
                end

                E_END:
                begin
                    CSN_reg     <= 1'b1;
                    SCLK_en     <= 1'b1;
                    SDATA_reg   <= 1'b0;
                    rx_byte     <= miso_shift;
                    eng_done    <= 1'b1;
                    gap_cnt     <= 8'd0;
                    es          <= E_GAP;
                end

                E_GAP:
                begin
                    if (gap_cnt >= frame_gap)
                        es <= E_IDLE;
                    else
                        gap_cnt <= gap_cnt + 8'd1;
                end
            endcase

            //----------------------------------------------------------------------------------
            //  Sequencer
            //----------------------------------------------------------------------------------
            case (st)

                //Wait for tx_start and load the packet (same handshake as the old module)
                ST_IDLE:
                begin
                    if (tx_start)
                    begin
                        if (ld_idx < 8'd2)
                        begin
                            tx_initialised_reg  <= 1'b0;
                            ld_idx              <= ld_idx + 8'd1;
                        end
                        else if (ld_idx < 8'd66)
                        begin
                            packet_reg          <= {packet_byte, packet_reg[511:8]};
                            ld_idx              <= ld_idx + 8'd1;
                        end
                        else
                        begin
                            tx_initialised_reg  <= 1'b1;
                            tx_done_reg         <= 1'b0;
                            tx_fail_r           <= 1'b0;
                            ld_idx              <= 8'd0;
                            tries               <= 4'd0;
                            retry               <= 3'd0;
                            vtries              <= 4'd0;
                            cfg_idx             <= 3'd0;
                            after_stby          <= ST_CFG_RD;
                            st                  <= ST_STBY_RD;
                        end
                    end
                    else
                    begin
                        ld_idx              <= 8'd0;
                        tx_initialised_reg  <= 1'b1;
                    end
                end

                //---- Make sure the chip is in standby (0x89) ----
                ST_STBY_RD:
                begin
                    issue_read(7'h01);
                    st <= ST_STBY_RD_W;
                end

                ST_STBY_RD_W:
                begin
                    if (eng_done)
                    begin
                        dbg_opmode_r <= rx_byte;
                        if (rx_byte == 8'h89)
                        begin
                            st <= after_stby;
                        end
                        else if (tries >= MAX_STBY_TRIES)
                        begin
                            tx_fail_r <= 1'b1;
                            if (fail_count != 8'hFF) fail_count <= fail_count + 8'd1;
                            st <= ST_FINISH;
                        end
                        else
                        begin
                            st <= ST_STBY_WR;
                        end
                    end
                end

                ST_STBY_WR:
                begin
                    issue_write(7'h01, 8'h89);
                    tries <= tries + 4'd1;
                    st    <= ST_STBY_WR_W;
                end

                ST_STBY_WR_W:
                begin
                    if (eng_done)
                    begin
                        tmr <= 24'd0;
                        st  <= ST_STBY_SETTLE;
                    end
                end

                ST_STBY_SETTLE:
                begin
                    if (tmr >= stby_settle)
                        st  <= ST_STBY_RD;
                    else
                        tmr <= tmr + 24'd1;
                end

                //---- Configuration registers: read, compare, write if different, read back ----
                ST_CFG_RD:
                begin
                    if (cfg_kind[cfg_idx])
                    begin
                        issue_write(cfg_addr[cfg_idx], cfg_data[cfg_idx]);
                        st <= ST_CFG_WR_W;
                    end
                    else
                    begin
                        issue_read(cfg_addr[cfg_idx]);
                        st <= ST_CFG_RD_W;
                    end
                end

                ST_CFG_RD_W:
                begin
                    if (eng_done)
                    begin
                        if (rx_byte == cfg_data[cfg_idx])
                        begin
                            cfg_advance;
                        end
                        else if (vtries >= MAX_VERIFY_TRIES)
                        begin
                            cfg_fail_r <= 1'b1;
                            cfg_advance;
                        end
                        else
                        begin
                            issue_write(cfg_addr[cfg_idx], cfg_data[cfg_idx]);
                            vtries <= vtries + 4'd1;
                            st     <= ST_CFG_WR_W;
                        end
                    end
                end

                ST_CFG_WR_W:
                begin
                    if (eng_done)
                    begin
                        if (cfg_kind[cfg_idx])
                            cfg_advance;
                        else
                            st <= ST_CFG_RD;
                    end
                end

                //---- Fill the FIFO ----
                ST_FIFO:
                begin
                    issue_fifo;
                    st <= ST_FIFO_W;
                end

                ST_FIFO_W:
                begin
                    if (eng_done)
                    begin
                        tmr <= 24'd0;
                        st  <= ST_PRETX;
                    end
                end

                //---- Confirm standby again, then ask for TX ----
                ST_PRETX:
                begin
                    if (tmr >= pre_tx_delay)
                    begin
                        tries      <= 4'd0;
                        after_stby <= ST_TX_WR;
                        st         <= ST_STBY_RD;
                    end
                    else
                    begin
                        tmr <= tmr + 24'd1;
                    end
                end

                ST_TX_WR:
                begin
                    issue_write(7'h01, 8'h8B);
                    poll_cnt <= 7'd0;
                    st       <= ST_TX_WR_W;
                end

                ST_TX_WR_W:
                begin
                    if (eng_done)
                        st <= ST_TX_POLL;
                end

                //---- Wait until RegOpMode really reads TX (0x8B) ----
                ST_TX_POLL:
                begin
                    issue_read(7'h01);
                    st <= ST_TX_POLL_W;
                end

                ST_TX_POLL_W:
                begin
                    if (eng_done)
                    begin
                        dbg_opmode_r <= rx_byte;
                        if (rx_byte == 8'h8B)
                        begin
                            tmr <= 24'd0;
                            tmo <= 24'd0;
                            st  <= ST_WAIT_DONE;
                        end
                        else if (poll_cnt >= MODE_POLL_MAX)
                        begin
                            st <= ST_FAIL;
                        end
                        else
                        begin
                            poll_cnt <= poll_cnt + 7'd1;
                            st       <= ST_TX_POLL;
                        end
                    end
                end

                //---- Wait for TxDone ----
                ST_WAIT_DONE:
                begin
                    tmo <= tmo + 24'd1;
                    if (tmo >= TX_TIMEOUT_TICKS)
                    begin
                        st <= ST_FAIL;
                    end
                    else if (TXDONE_FROM_DIO0)
                    begin
                        if (dio0_s)
                        begin
                            poll_cnt <= 7'd0;
                            st       <= ST_FIN_OP;
                        end
                    end
                    else
                    begin
                        if (tmr >= irq_poll_gap)
                        begin
                            tmr <= 24'd0;
                            issue_read(7'h12);
                            st  <= ST_IRQ_W;
                        end
                        else
                        begin
                            tmr <= tmr + 24'd1;
                        end
                    end
                end

                ST_IRQ_W:
                begin
                    if (eng_done)
                    begin
                        dbg_irq_r <= rx_byte;
                        if (rx_byte[3])                 //TxDone
                        begin
                            poll_cnt <= 7'd0;
                            st       <= ST_FIN_OP;
                        end
                        else
                        begin
                            st <= ST_WAIT_DONE;
                        end
                    end
                end

                //---- Packet sent: check the chip went back to standby, clear flags ----
                ST_FIN_OP:
                begin
                    issue_read(7'h01);
                    st <= ST_FIN_OP_W;
                end

                ST_FIN_OP_W:
                begin
                    if (eng_done)
                    begin
                        dbg_opmode_r <= rx_byte;
                        if (rx_byte == 8'h89)
                        begin
                            st <= ST_FIN_CLR;
                        end
                        else if (poll_cnt >= MODE_POLL_MAX)
                        begin
                            tries      <= 4'd0;
                            after_stby <= ST_FIN_CLR;
                            st         <= ST_STBY_WR;
                        end
                        else
                        begin
                            poll_cnt <= poll_cnt + 7'd1;
                            st       <= ST_FIN_OP;
                        end
                    end
                end

                ST_FIN_CLR:
                begin
                    issue_write(7'h12, 8'hFF);
                    st <= ST_FIN_CLR_W;
                end

                ST_FIN_CLR_W:
                begin
                    if (eng_done)
                    begin
                        dbg_irq_r <= rx_byte;           //Echo of the flags before they were cleared
                        st        <= ST_FINISH;
                    end
                end

                //---- TX never started or never finished: force standby and try again ----
                ST_FAIL:
                begin
                    if (fail_count != 8'hFF) fail_count <= fail_count + 8'd1;
                    issue_write(7'h01, 8'h89);
                    st <= ST_FAIL_W;
                end

                ST_FAIL_W:
                begin
                    if (eng_done)
                    begin
                        tmr <= 24'd0;
                        st  <= ST_FAIL_SETTLE;
                    end
                end

                ST_FAIL_SETTLE:
                begin
                    if (tmr >= stby_settle)
                    begin
                        if (retry < MAX_TX_RETRY)
                        begin
                            retry      <= retry + 3'd1;
                            tries      <= 4'd0;
                            after_stby <= ST_TX_WR;     //FIFO is still loaded, only TX is repeated
                            st         <= ST_STBY_RD;
                        end
                        else
                        begin
                            tx_fail_r <= 1'b1;
                            st        <= ST_FIN_CLR;
                        end
                    end
                    else
                    begin
                        tmr <= tmr + 24'd1;
                    end
                end

                ST_FINISH:
                begin
                    tx_done_reg <= 1'b1;
                    st          <= ST_IDLE;
                end

                default:
                begin
                    st <= ST_IDLE;
                end
            endcase
        end
    end


    //--------------------------------------------------------------------------------------------------
    //  Assignment
    //--------------------------------------------------------------------------------------------------

    assign CSN              = CSN_reg;
    assign SDATA            = SDATA_reg;
    assign SCLK_en_tx       = SCLK_en;

    assign tx_done          = tx_done_reg;
    assign tx_initialised   = tx_initialised_reg;

    assign dbg_opmode       = dbg_opmode_r;
    assign dbg_irq          = dbg_irq_r;
    assign dbg_fail_count   = fail_count;
    assign dbg_tx_fail      = tx_fail_r;
    assign dbg_cfg_fail     = cfg_fail_r;
    assign dbg_state        = st;

endmodule