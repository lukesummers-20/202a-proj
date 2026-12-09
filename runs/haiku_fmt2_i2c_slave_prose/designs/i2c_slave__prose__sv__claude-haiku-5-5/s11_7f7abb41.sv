module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [1:0] {S_IDLE, S_ADDR, S_WDATA, S_RDATA} state_t;

    state_t state;

    // Input filtering (pulses of 4 cycles or fewer are ignored)
    logic       scl_q, sda_q;
    logic [2:0] scl_cnt, sda_cnt;
    logic       scl_prev, sda_prev;

    // Protocol engine
    logic [3:0] bitcnt;     // slot index within byte: 0..7 data, 8 ack
    logic [7:0] shreg;      // receive shift register
    logic [7:0] txsh;       // transmit shift register
    logic [7:0] ptr;        // register pointer
    logic       first;      // next write byte is the pointer byte

    logic [7:0] r0, r1, r2, r3;

    logic [3:0] newk;
    logic [7:0] rdmux;
    logic       scl_rise, scl_fall, start_ev, stop_ev;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    // Glitch filters: a level change is accepted only after it has persisted 5 clk cycles
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_q   <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            if (scl != scl_q) begin
                if (scl_cnt == 3'd4) begin
                    scl_q   <= scl;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_i != sda_q) begin
                if (sda_cnt == 3'd4) begin
                    sda_q   <= sda_i;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_q;
            sda_prev <= sda_q;
        end
    end

    always_comb begin
        scl_rise = scl_q & ~scl_prev;
        scl_fall = ~scl_q & scl_prev;
        start_ev = ~sda_q & sda_prev & scl_q;
        stop_ev  =  sda_q & ~sda_prev & scl_q;
        newk     = (bitcnt == 4'd8) ? 4'd0 : (bitcnt + 4'd1);
    end

    // Register read mux
    always_comb begin
        case (ptr)
            8'd0:    rdmux = r0;
            8'd1:    rdmux = r1;
            8'd2:    rdmux = r2;
            8'd3:    rdmux = r3;
            8'd4:    rdmux = reg4_i;
            8'd5:    rdmux = reg5_i;
            8'd6:    rdmux = reg6_i;
            8'd7:    rdmux = reg7_i;
            default: rdmux = 8'h00;
        endcase
    end

    // Main protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
            shreg  <= 8'd0;
            txsh   <= 8'd0;
            ptr    <= 8'd0;
            first  <= 1'b0;
            r0     <= 8'd0;
            r1     <= 8'd0;
            r2     <= 8'd0;
            r3     <= 8'd0;
        end else begin
            if (start_ev) begin
                state  <= S_ADDR;
                bitcnt <= 4'd8;
            end else if (stop_ev) begin
                state <= S_IDLE;
            end else if (scl_rise) begin
                case (state)
                    S_ADDR, S_WDATA: begin
                        if (bitcnt < 4'd8)
                            shreg <= {shreg[6:0], sda_q};
                    end
                    S_RDATA: begin
                        if (bitcnt == 4'd8 && sda_q)
                            state <= S_IDLE;   // master NACK: stop sending
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR: begin
                        bitcnt <= newk;
                        if (newk == 4'd8) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                first <= 1'b1;
                                state <= shreg[0] ? S_RDATA : S_WDATA;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end

                    S_WDATA: begin
                        bitcnt <= newk;
                        if (newk == 4'd8) begin
                            sda_o <= 1'b0;   // acknowledge every byte
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
                            end else begin
                                case (ptr[1:0])
                                    2'd0: if (ptr[7:2] == 6'd0) r0 <= shreg;
                                    2'd1: if (ptr[7:2] == 6'd0) r1 <= shreg;
                                    2'd2: if (ptr[7:2] == 6'd0) r2 <= shreg;
                                    2'd3: if (ptr[7:2] == 6'd0) r3 <= shreg;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end

                    S_RDATA: begin
                        bitcnt <= newk;
                        if (newk == 4'd0) begin
                            sda_o <= rdmux[7];
                            txsh  <= {rdmux[6:0], 1'b0};
                        end else if (newk == 4'd8) begin
                            sda_o <= 1'b1;   // release for master ACK/NACK
                            ptr   <= ptr + 8'd1;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                        end
                    end

                    default: ;
                endcase
            end
        end
    end

endmodule
