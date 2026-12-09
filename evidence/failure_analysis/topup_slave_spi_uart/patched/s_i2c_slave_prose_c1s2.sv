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
        S_IGNORE  = 3'd0,
        S_RX      = 3'd1,
        S_ACKWAIT = 3'd2,
        S_ACK_TX  = 3'd3,
        S_TX      = 3'd4,
        S_ACK_RX  = 3'd5
    } state_t;

    typedef enum logic [1:0] {
        P_ADDR = 2'd0,
        P_PTR  = 2'd1,
        P_DATA = 2'd2
    } phase_t;

    state_t state;
    phase_t phase;

    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [5:0] scl_h, sda_h;
    logic scl_f, sda_f, scl_d, sda_d;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [2:0] cnt;
    logic       mode_read;
    logic       m_ack;

    logic [7:0] rd_data;
    logic [7:0] rx_byte;

    always_comb begin
        rd_data = 8'h00;
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: rd_data = reg0_o;
                3'd1: rd_data = reg1_o;
                3'd2: rd_data = reg2_o;
                3'd3: rd_data = reg3_o;
                3'd4: rd_data = reg4_i;
                3'd5: rd_data = reg5_i;
                3'd6: rd_data = reg6_i;
                default: rd_data = reg7_i;
            endcase
        end
        rx_byte = {sh[6:0], sda_f};
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_c  = scl_f & sda_d & ~sda_f;
        stop_c   = scl_f & ~sda_d & sda_f;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_h  <= 6'h3F; sda_h <= 6'h3F;
            scl_f  <= 1'b1; sda_f <= 1'b1;
            scl_d  <= 1'b1; sda_d <= 1'b1;
            state  <= S_IGNORE;
            phase  <= P_ADDR;
            sda_o  <= 1'b1;
            cnt    <= 3'd0;
            sh     <= 8'h00;
            mode_read <= 1'b0;
            m_ack  <= 1'b0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_h  <= {scl_h[4:0], scl_s2};
            sda_h  <= {sda_h[4:0], sda_s2};
            if (scl_h == 6'h3F) scl_f <= 1'b1;
            else if (scl_h == 6'h00) scl_f <= 1'b0;
            if (sda_h == 6'h3F) sda_f <= 1'b1;
            else if (sda_h == 6'h00) sda_f <= 1'b0;
            scl_d <= scl_f;
            sda_d <= sda_f;

            if (start_c) begin
                state <= S_RX;
                phase <= P_ADDR;
                cnt   <= 3'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGNORE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IGNORE: begin
                        sda_o <= 1'b1;
                    end
                    S_RX: begin
                        if (scl_rise) begin
                            sh  <= rx_byte;
                            cnt <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                case (phase)
                                    P_ADDR: begin
                                        if (rx_byte[7:1] == 7'h3C) begin
                                            mode_read <= rx_byte[0];
                                            phase     <= P_PTR;
                                            state     <= S_ACKWAIT;
                                        end else begin
                                            state <= S_IGNORE;
                                        end
                                    end
                                    P_PTR: begin
                                        ptr   <= rx_byte;
                                        phase <= P_DATA;
                                        state <= S_ACKWAIT;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: reg0_o <= rx_byte;
                                            8'd1: reg1_o <= rx_byte;
                                            8'd2: reg2_o <= rx_byte;
                                            8'd3: reg3_o <= rx_byte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= S_ACKWAIT;
                                    end
                                endcase
                            end
                        end
                    end
                    S_ACKWAIT: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK_TX;
                        end
                    end
                    S_ACK_TX: begin
                        if (scl_fall) begin
                            cnt <= 3'd0;
                            if (mode_read) begin
                                sh    <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 3'd7) begin
                                sda_o <= 1'b1;
                                state <= S_ACK_RX;
                            end else begin
                                cnt   <= cnt + 3'd1;
                                sda_o <= sh[6];
                                sh    <= {sh[6:0], 1'b0};
                            end
                        end
                    end
                    S_ACK_RX: begin
                        sda_o <= 1'b1;
                        if (scl_rise) m_ack <= ~sda_f;
                        if (scl_fall) begin
                            if (m_ack) begin
                                sh    <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                cnt   <= 3'd0;
                                state <= S_TX;
                            end else begin
                                state <= S_IGNORE;
                            end
                        end
                    end
                    default: state <= S_IGNORE;
                endcase
            end
        end
    end

endmodule
