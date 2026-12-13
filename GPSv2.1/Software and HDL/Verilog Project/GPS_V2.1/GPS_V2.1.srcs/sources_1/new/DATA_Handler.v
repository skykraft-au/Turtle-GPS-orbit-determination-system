`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:         Skykraft
// Engineer:        Dino Colling
// 
// Create Date:     17.11.2026 12:00:00
// Design Name: 
// Module Name:     DATA_Handler
// Project Name:    Turtle GPS
// Target Devices: 
// Tool Versions: 
// Description:     1. When triggered it takes data 2 bits at a time from the ADC and stores it in a fifo
//                  2. Reads 448 bits (224 two-bit words) from the FIFO at a time and compiles these into a 512 bit data packet
//                     with a 64 bit header: satellite ID (24 bits), packet index (12 bits), user defined bits (28 bits)
//                  3. Sends these bits to the LORA transmission module to downlink
//                  4. Repeats until FIFO is empty and transmission is complete
// 
// Dependencies:    None
// 
// Revision:
// Revision 1.00 - Turtle GPS v2.1
// Revision 1.01 - Fixes:
//                 * packet build aligned to a standard (non first-word-fall-through) FIFO
//                 * FIFO full flag guards the sample counter; a full FIFO starts transmission
//                 * FIFO is drained after reset / power-up and reset can no longer be overridden
//                 * first sample block is no longer one sample longer than the others
//                 * comments corrected
// Revision 1.02 - Changes:
//                 * Added flag to disable the Data_Processing Module when it is not being used
//                 * Added a full stack transmission done signal for the control module
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module DATA_Handler #(
        parameter   [7:0]       data_Transmission    = 8'h80, //Placeholder parameters to be overwritten
        parameter   [7:0]       period_Sample        = 0,
        parameter   [3:0]       data_Sample          = 0
    )
    (
        input wire              clk,
        input wire              SPI_Tick,
        input wire              ADC_CLK,
        input wire              tx_done,
        input wire  [1:0]       Data,
        input wire              SAMPLE_BEGIN,
        input wire              reset,
        input wire              tx_initialised,
        output wire [7:0]       packet_byte,
        output wire             tx_start,
        output wire             ADC_Tick,
        output wire             transmit_stack_complete
    );
    

    //--------------------------------------------------------------------------------------------------
    //  Parameters
    //--------------------------------------------------------------------------------------------------

    localparam fifo_data_count_max   = data_Transmission*1000;

    //--------------------------------------------------------------------------------------------------
    //  Registers for Data Packet
    //--------------------------------------------------------------------------------------------------

    reg [511:0] packet_reg                      = 0;

    reg [511:0] packet_reg_transfer             = 0;
    reg [7:0]   packet_reg_transfer_byte        = 0;
    reg [7:0]   packet_reg_transfer_byte_index  = 0;

    reg [10:0]  packet_data_index               = 0;
    reg [27:0]  USER_DEFINED_BITS               = 28'hfffffff;      //28 bits up to the user to define
    reg [11:0]  fifo_packet_index               = 12'h00;           //Index for transmission packets in a full fifo read
    reg [23:0]  satellite_id                    = 24'hf00b02;       //Satellite ID Code

    reg         changed                         = 1;
    reg         changed_d                       = 1;

    reg         tx_start_reg                    = 0;
    reg         TRANSMIT_BEGIN                  = 0;
    reg         transmit_stack_complete_reg     = 0;

    reg [30:0]  delay_reg                       = 0;
    reg [6:0]   counter                         = 0;

    reg [28:0] sample_counter                   = 0;
    reg [12:0] sample_loop                      = 1;

    reg         full_m                          = 0;                //FIFO full flag synchronised into clk
    reg         full_s                          = 0;
    reg         fill_done                       = 0;                //FIFO filled up before data_Transmission words were stored
    reg         flush                           = 1;                //1 = draining stale words out of the FIFO
    reg [4:0]   flush_cnt                       = 0;
    reg         count_clr                       = 0;                //Asks the ADC_Tick domain to clear fifo_data_count
    

    //--------------------------------------------------------------------------------------------------
    //  Wires for FIFO
    //--------------------------------------------------------------------------------------------------

    wire full_flag;
    wire empty_flag;
    wire wr_en;
    wire rd_en;
    wire [1:0] dout;
    wire [1:0] din;
    wire sample_tick;
    
    
    //--------------------------------------------------------------------------------------------------
    //  Registers for FIFO
    //--------------------------------------------------------------------------------------------------

    reg wr_en_reg               = 0;
    reg rd_en_reg               = 0;
    reg [18:0] fifo_data_count  = 0;
    reg sample_tick_reg         = 0;
    

    //--------------------------------------------------------------------------------------------------
    //  ADC Clock Instantiation
    //--------------------------------------------------------------------------------------------------

    ADC_Clock ADC_CLOCK (
        .clk(clk),
        .ADC_CLK(ADC_CLK),
        .ADC_Tick(ADC_Tick)
    );
    

    //--------------------------------------------------------------------------------------------------
    //  Fifo instantiation
    //--------------------------------------------------------------------------------------------------

    fifo_gps_data FIFO (
        .wr_clk(sample_tick),
        .rd_clk(clk),
        .full(full_flag),
        .empty(empty_flag),
        .wr_en(wr_en),
        .rd_en(rd_en),
        .din(Data),                                       //Links Data to FIFO data input
        .dout(dout)
    );


    //--------------------------------------------------------------------------------------------------
    //  Main Clock Sequential Logic and Reset
    //--------------------------------------------------------------------------------------------------

    always @(posedge clk) 
    begin
        full_m                          <= full_flag;                           //CHANGED: full is generated in the sample_tick domain
        full_s                          <= full_m;
        transmit_stack_complete_reg     <= 0;

        if (reset == 1)
        begin
            TRANSMIT_BEGIN              <= 0;
            rd_en_reg                   <= 0;
            wr_en_reg                   <= 0;
            tx_start_reg                <= 0;

            changed                     <= 1;
            changed_d                   <= 1;

            packet_reg                  <= 0;
            packet_data_index           <= 0;
            fifo_packet_index           <= 0;

            delay_reg                   <= 0;                                   //CHANGED: clear state left over from the previous run
            sample_counter              <= 0;
            sample_loop                 <= 1;
            fill_done                   <= 0;

            flush                       <= 1;                                   //Drain the FIFO after reset
            flush_cnt                   <= 0;
            count_clr                   <= 1;                                   //Clear fifo_data_count (done in the ADC_Tick domain)
        end
        else                                                                    //Everything below only runs outside reset, so reset can no longer be overridden
        begin

        if (fifo_data_count == 0)                                               //Count cleared, release the request
        begin
            count_clr                   <= 0;
        end

        if (flush == 1)                                                         //Read out stale words until the FIFO has stayed empty for 32 clocks
        begin
            rd_en_reg                   <= 1;

            if (empty_flag == 1)
            begin
                if (flush_cnt == 5'd31)
                begin
                    flush               <= 0;
                    rd_en_reg           <= 0;
                end
                else
                begin
                    flush_cnt           <= flush_cnt + 1;
                end
            end
            else
            begin
                flush_cnt               <= 0;
            end
        end

        if ((full_s == 1) && (empty_flag == 0) && (flush == 0))                 //FIFO full before data_Transmission words: stop sampling and send what is stored
        begin
            fill_done                   <= 1;
        end


        if ((SAMPLE_BEGIN == 1) && (fifo_data_count < fifo_data_count_max) &&
            (fill_done == 0) && (full_s == 0) && (flush == 0) && (count_clr == 0))  //Manages write to the FIFO and integrates the sample period and data length parameters
        begin
            if (data_Sample == 0)
            begin
                wr_en_reg               <= 1;
            end
            else
            begin
                if (fifo_data_count < data_Sample*1000*sample_loop)
                begin
                    wr_en_reg           <= 1;
                end
                else if (sample_counter <= period_Sample*100_000)
                begin
                    sample_counter      <= sample_counter + 1;

                    wr_en_reg           <= 0;
                end
                else
                begin
                    sample_counter      <= 0;
                    sample_loop         <= sample_loop + 1;
                end
            end
        end
        else
        begin
            wr_en_reg                   <= 0;

            if (((fifo_data_count == fifo_data_count_max) || (fill_done == 1)) && (flush == 0) && (count_clr == 0))
            begin
                TRANSMIT_BEGIN          <= 1;
            end
        end

        if ((tx_done == 0) && (changed == 0))                                   //Triggers on low of tx_done
        begin
            changed                     <= 1;
            tx_start_reg                <= 0;
        end 
        else if (tx_done == 1)
        begin
            changed                     <= 0;
        end

        if ((changed_d == 0) && (tx_done == 1))                                 //Triggers on high of tx_done
        begin
            changed_d                   <= 1;

            delay_reg                   <= 1;

            if (empty_flag == 0)                                                //Increments the packet index
            begin
                fifo_packet_index       <= fifo_packet_index + 1;
            end

            if ((empty_flag == 1) && (TRANSMIT_BEGIN == 1)) 
            begin
                TRANSMIT_BEGIN              <= 0;
                transmit_stack_complete_reg <= 1;
            end
        end
        else if (tx_done == 0)
        begin
            changed_d                   <= 0;
        end

        if ((delay_reg != 0) && (delay_reg < 99_999))
        begin
            delay_reg                   <= delay_reg + 1;
        end
        else if (delay_reg == 99_999)
        begin
            delay_reg <= 0;
            if (empty_flag != 1) 
            begin
                packet_data_index       <= 0;
            end
        end

        if (TRANSMIT_BEGIN == 1)                                                //Builds data packet when triggered
        begin
            //  index 0: rd_en goes high (first read happens on the next edge)
            //  index 1: wait one clock for the first word
            //  index 2, 4, ..., 448: shift in one word per clock (224 words)
            //  index 446: rd_en goes low, so exactly 224 reads happen (the 224th word is shifted in at index 448)
            if (packet_data_index == 0)
            begin
                rd_en_reg               <= 1;
                packet_data_index       <= packet_data_index + 1;
            end 
            else if (packet_data_index == 1)
            begin
                packet_data_index       <= packet_data_index + 1;
            end
            else if (packet_data_index < 449) 
            begin
                packet_reg              <= {packet_reg[509:0], dout};               //For LSB to MSB

                packet_data_index       <= packet_data_index + 2;

                if (packet_data_index == 446) begin
                    rd_en_reg           <= 0;
                end
            end
            else if (packet_data_index < 477) 
            begin
                packet_reg[475:448]     <= USER_DEFINED_BITS;
                packet_data_index       <= 477;
            end 
            else if (packet_data_index < 489) 
            begin
                packet_reg[487:476]     <= fifo_packet_index;
                packet_data_index       <= 489;
            end 
            else if (packet_data_index < 513)
            begin
                packet_reg[511:488]     <= satellite_id;
                packet_data_index       <= 513;
                tx_start_reg            <= 1;
            end
        end

        end                                                                     //End of the not-in-reset branch
    end


    //--------------------------------------------------------------------------------------------------
    //  Additional Sequential Logic for indexing
    //--------------------------------------------------------------------------------------------------

    always @(posedge ADC_Tick)
    begin
        if (count_clr == 1)                                                     //CHANGED: was (fifo_data_count > 0) && (reset == 1); the request is held until the count reads 0
        begin
            fifo_data_count             <= 0;
        end

        if (counter == 7)                                                       // Changed to 7 for 2 MHz IQ data
        begin
            if ((wr_en_reg == 1) && (full_flag == 0) && (count_clr == 0))       //No count increment (or write pulse) when the FIFO is full or being cleared
            begin
                fifo_data_count         <= fifo_data_count + 1;
                sample_tick_reg         <= 1;
                counter                 <= 0;
            end
        end
        else
        begin
            sample_tick_reg             <= 0;
            counter                     <= counter + 1;
        end
    end

    //--------------------------------------------------------------------------------------------------
    //  Additional Sequential Logic for packet transfer between modules
    //--------------------------------------------------------------------------------------------------

    localparam PACKET_BYTES = 64;

    always @(posedge SPI_Tick)
    begin
        if (tx_initialised == 0)
        begin
            if (packet_reg_transfer_byte_index < 1)
            begin
                packet_reg_transfer             <= packet_reg;

                packet_reg_transfer_byte_index  <= packet_reg_transfer_byte_index + 1;
            end
            else if (packet_reg_transfer_byte_index < PACKET_BYTES + 1)
            begin
                packet_reg_transfer_byte        <= packet_reg_transfer[7:0];
                packet_reg_transfer             <= {8'h00, packet_reg_transfer[511:8]};

                packet_reg_transfer_byte_index  <= packet_reg_transfer_byte_index + 1;
            end
        end
        else if (tx_initialised == 1)
        begin
            packet_reg_transfer_byte_index      <= 0;
        end
    end
    
    
    //--------------------------------------------------------------------------------------------------
    //  Assignments for FIFO and Transmission
    //--------------------------------------------------------------------------------------------------

    assign wr_en                    = wr_en_reg;
    assign rd_en                    = rd_en_reg;

    assign sample_tick              = sample_tick_reg;
    
    assign packet_byte              = packet_reg_transfer_byte;
    assign tx_start                 = tx_start_reg;

    assign transmit_stack_complete  = transmit_stack_complete_reg;
    

endmodule