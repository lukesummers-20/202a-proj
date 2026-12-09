module i2c_sync_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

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

    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,  // not addressed, ignoring bus until START
        S_ADDR  = 3'd1,  // receiving address byte
        S_AACK  = 3'd2,  // driving ACK for address byte
        S_WRECV = 3'd3,  // receiving write data byte
        S_WACK  = 3'd4,  // driving ACK for write data byte
        S_RSEND = 3'd5,  // sending read data bit
        S_RACK  = 3'd6   // waiting for master ACK/NACK after read byte
    } state_t;

    state_t      state;
    logic [2:0]  bitcnt;
    logic [7:0]  shreg;
    logic        rw;
    logic        first;
    logic [7:0]  ptr;
    logic [7:0]  rx_byte;
    logic [7:0]  rd_byte;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic scl_rise, scl_fall, start_ev, stop_ev;

    i2c_sync_filter u_scl_f (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_sync_filter u_sda_f (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_ev = ~sda_f & sda_p & scl_f;
    assign stop_ev  =  sda_f & ~sda_p & scl_f;

    always_comb begin
        rx_byte = {shreg[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 3'd0;
            shreg  <= 8'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            ptr    <= 8'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            state  <= S_ADDR;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            state  <= S_IDLE;
            bitcnt <= 3'd0;
            sda_o  <= 1'b1;
        end else if (scl_rise) begin
            case (state)
                S_ADDR: begin
                    shreg  <= rx_byte;
                    if (bitcnt == 3'd7) begin
                        bitcnt <= 3'd0;
                        if (rx_byte[7:1] == 7'h3C) begin
                            state <= S_AACK;
                            rw    <= sda_f;
                        end else begin
                            state <= S_IDLE;
                        end
                    end else begin
                        bitcnt <= bitcnt + 3'd1;
                    end
                end

                S_AACK: begin
                    bitcnt <= 3'd0;
                    if (rw) begin
                        state <= S_RSEND;
                        shreg <= rd_byte;
                    end else begin
                        state <= S_WRECV;
                        first <= 1'b1;
                    end
                end

                S_WRECV: begin
                    shreg <= rx_byte;
                    if (bitcnt == 3'd7) begin
                        bitcnt <= 3'd0;
                        state  <= S_WACK;
                        if (first) begin
                            ptr   <= rx_byte;
                            first <= 1'b0;
                        end else begin
                            ptr <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= rx_byte;
                                8'd1: reg1_o <= rx_byte;
                                8'd2: reg2_o <= rx_byte;
                                8'd3: reg3_o <= rx_byte;
                                default: ;
                            endcase
                        end
                    end else begin
                        bitcnt <= bitcnt + 3'd1;
                    end
                end

                S_WACK: begin
                    bitcnt <= 3'd0;
                    state  <= S_WRECV;
                end

                S_RSEND: begin
                    shreg <= {shreg[6:0], 1'b0};
                    if (bitcnt == 3'd7) begin
                        bitcnt <= 3'd0;
                        state  <= S_RACK;
                        ptr    <= ptr + 8'd1;
                    end else begin
                        bitcnt <= bitcnt + 3'd1;
                    end
                end

                S_RACK: begin
                    if (sda_f == 1'b0) begin
                        state  <= S_RSEND;
                        bitcnt <= 3'd0;
                        shreg  <= rd_byte;
                    end else begin
                        state  <= S_IDLE;
                        bitcnt <= 3'd0;
                    end
                end

                default: begin
                    // S_IDLE: ignore everything until START
                end
            endcase
        end else if (scl_fall) begin
            case (state)
                S_AACK:  sda_o <= 1'b0;
                S_WACK:  sda_o <= 1'b0;
                S_RSEND: sda_o <= shreg[7];
                default: sda_o <= 1'b1;
            endcase
        end
    end

endmodule
