`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:         Skykraft
// Engineer:        Dino Colling
// 
// Create Date:     17.11.2026 12:00:00
// Design Name: 
// Module Name:     GPS_Control
// Project Name:    Turtle GPS
// Target Devices: 
// Tool Versions: 
// Description:     Connects buttons on wires to begin wires as desired and triggers the PSRD
// 
// Dependencies:    None
// 
// Revision:
// Revision 1.00 - Turtle GPS v2.1
// Revision 1.01 - Changes: 
//                 * Added localparameters for all timing to improve clarity
//                 * Added transmit_stack_complete to improve timing and ensure packets are not cut
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module GPS_Control #(
        parameter   [11:0]  period_Transmission     = 0, //Placeholder parameters to be overwritten
        parameter   [31:0]  sample_time             = 0,
        parameter   [7:0]   data_Transmission       = 0,
        parameter   [7:0]   period_Sample           = 0
    )
    (
        input wire          clk,
        input wire          I0,
        input wire          transmit_stack_complete,
        output wire         MAX_CONFIG_BEGIN,
        output wire         LORA_CONFIG_BEGIN,
        output wire         SAMPLE_BEGIN,
        output wire         data_processing_enable,
        output wire         max_enable,
        output wire         reset
    );

    //--------------------------------------------------------------------------------------------------
    //  Delay Parameters
    //--------------------------------------------------------------------------------------------------

    localparam  integer seconds_to_clk              = 100_000_000;                                  // Conversion parameter: 1 second = 100,000,000 clock cycles

    localparam  integer config_time                 = seconds_to_clk*1;                             // Time allowed for the configuration sequence to occur in both MAX2771 and LoRa
    localparam  integer PRNG_time                   = seconds_to_clk*0.2 + config_time;             // Time allowed for the PRN to be generated
    localparam  integer PRNG_stop                   = seconds_to_clk*0.01 + PRNG_time;              // Time allocated for the PRNG enable register to reset
    localparam  integer pre_transmission_delay      = seconds_to_clk*0.01 + PRNG_stop;              // Initial delay, without the PRD, before the transmission sequence begins

    localparam  integer transmit_stack_delay        = seconds_to_clk*4;                             // Delays the next transmission stack
    localparam  integer pre_sample_delay            = seconds_to_clk*0.01 + transmit_stack_delay;   // Delay before sampling begins
    localparam  integer sampling_time_delay         = sample_time + (period_Sample+50)*100_000;     // Total time required for the sampling to occur

    //--------------------------------------------------------------------------------------------------
    //  Registers and wires
    //--------------------------------------------------------------------------------------------------

    reg         MAX_CONFIG_BEGIN_reg        = 0;
    reg         LORA_CONFIG_BEGIN_reg       = 0;
    reg         SAMPLE_BEGIN_reg            = 0;
    reg         reset_reg                   = 0;
    reg         max_enable_reg              = 1;

    reg         config_run                  = 0;
    reg [40:0]  delay_counter               = 0;

    reg         random_number_request_reg   = 0;
    reg         data_processing_enable_reg  = 0;

    wire        random_number_request;
    wire [7:0]  random_number;

    //--------------------------------------------------------------------------------------------------
    //  Instantiate the Pseudo-random number generator
    //--------------------------------------------------------------------------------------------------

    Pseudo_Random_Number_Generator PRNG (
        .clk(clk),
        .I0(I0),
        .random_number_request(random_number_request),
        .random_number(random_number)
    );

    //--------------------------------------------------------------------------------------------------
    //  Sequential Logic and Control of Sequence including delay
    //--------------------------------------------------------------------------------------------------

    always @(posedge clk) 
    begin
        reset_reg                   <= 0;

        if (config_run == 0)
        begin
            if (delay_counter < config_time)
            begin
                delay_counter               <= delay_counter + 1;

                MAX_CONFIG_BEGIN_reg        <= 1;
                LORA_CONFIG_BEGIN_reg       <= 1;
                SAMPLE_BEGIN_reg            <= 0;
            end
            else if (delay_counter < PRNG_time)
            begin
                delay_counter               <= delay_counter + 1;

                MAX_CONFIG_BEGIN_reg        <= 0;
                LORA_CONFIG_BEGIN_reg       <= 0;
                random_number_request_reg   <= 1;
            end
            else if (delay_counter < PRNG_stop)
            begin
                delay_counter               <= delay_counter + 1;

                random_number_request_reg   <= 0;
            end
            else if (delay_counter < pre_transmission_delay)// + (seconds_to_clk*random_number))
            begin
                delay_counter               <= delay_counter + 1;
            end
            else
            begin
                delay_counter               <= 0;

                config_run                  <= 1;
            end
        end
        else
        begin
            if (delay_counter < transmit_stack_delay)
            begin
                delay_counter               <= delay_counter + 1;
            end
            else if (delay_counter < pre_sample_delay)
            begin
                delay_counter               <= delay_counter + 1;
                max_enable_reg              <= 1;
                data_processing_enable_reg  <= 1;
            end
            else if (delay_counter < sampling_time_delay + pre_sample_delay)
            begin
                delay_counter               <= delay_counter + 1;
                SAMPLE_BEGIN_reg            <= 1;
            end
            else if (delay_counter < sampling_time_delay + pre_sample_delay + 1000)       //Disables data processing module and LED after sampling is complete
            begin
                delay_counter               <= delay_counter + 1;
                SAMPLE_BEGIN_reg            <= 0;
                data_processing_enable_reg  <= 0;
                max_enable_reg              <= 0;
            end
            else if (transmit_stack_complete)
            begin
                delay_counter               <= 0;
                reset_reg                   <= 1;
            end
        end
    end
    

    //--------------------------------------------------------------------------------------------------
    //  Assignment
    //--------------------------------------------------------------------------------------------------

    assign MAX_CONFIG_BEGIN         = MAX_CONFIG_BEGIN_reg;
    assign LORA_CONFIG_BEGIN        = LORA_CONFIG_BEGIN_reg;
    assign SAMPLE_BEGIN             = SAMPLE_BEGIN_reg;
    assign reset                    = reset_reg;

    assign random_number_request    = random_number_request_reg;
    assign data_processing_enable   = data_processing_enable_reg;
    assign max_enable               = max_enable_reg;
    

endmodule
